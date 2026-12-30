--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces;
with Octets; use Octets;

--  What a running program sends over its serial port, as rows for the monitor. Called by Devices.Monitor, which makes
--  JSON of the rows.
--
--  Machine.Blocking.Log_Sink sends an event as 7 bytes: its level (0 .. 4), the number of the event (2 bytes, high
--  byte first) and a value (4 bytes, high byte first). There is no mark where one begins. So a pause in the stream
--  counts as a boundary, and until there was one, the numbers that the source declares tell where an event may
--  begin. They also tell when a byte was lost: then a few events are read wrong before that is noticed. No level is
--  a letter, so text can stand between events.
--
--  For what arrives, call Pause, then Next_Row until there is no row left.
--
--  SPARK: proved to have no run-time error and to come to an end in each call, whatever the program sends, in any
--  portions. That it finds the events is tested, not proved.
package Event_Streams with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and its caller is not proved
   pragma Unevaluated_Use_Of_Old (Allow);   --  'Old behind "then"; it is evaluated at the beginning all the same

   --  Events finds events and shows what lies between them as text or, if it is none, as bytes. Text shows lines, with
   --  a dot for each byte that is no character. Hex shows 16 bytes a row.
   type Modes is (Events, Text, Hex);

   --  As in Machine.Log
   type Levels is (Error, Warning, Info, Debug, Trace);

   type Event_Id is mod 2 ** 16;

   type Row_Kinds is (Event, Text, Bytes);

   Longest_Text : constant := 3 * 160 - 1;      --  "0A FF" for 160 bytes

   type Row is record
      Kind    : Row_Kinds := Text;

      --  Of an event:
      Level   : Levels := Error;
      Id      : Event_Id := 0;
      Value   : Interfaces.Integer_32 := 0;     --  signed, like the ones the sample sends
      BME280  : Boolean := False;               --  it comes from this crate, and the source does not declare it

      --  Of the others: Text (1 .. Length), in UTF-8; for Bytes their numbers
      Length  : Natural range 0 .. Longest_Text := 0;
      Text    : String (1 .. Longest_Text) := [others => ' '];
   end record;

   --  The events that the driver of the BME280 declares in its body, which the IDE does not have (bme280.adb of
   --  ada-machine)
   subtype BME280_Events is Event_Id range 1 .. 3;

   type Stream is limited private;

   --  What every operation needs and keeps
   function Is_Valid (S : Stream) return Boolean;

   --  Nothing more can be said about what has arrived, before more comes or a pause.
   function Is_Drained (S : Stream) return Boolean;

   --  How many bytes wait for more. As long as this is not 0, the caller has to come back after a while also without
   --  bytes; else the end of a text would never be shown.
   function Pending (S : Stream) return Natural
   with Pre => Is_Valid (S);

   --  BME280: the program uses this crate.
   procedure Start (S : in out Stream; Mode : Modes; BME280 : Boolean)
   with Always_Terminates, Post => Is_Valid (S) and then Is_Drained (S);

   --  The source declares the event Id.
   procedure Declare_Event (S : in out Stream; Id : Event_Id)
   with
     Always_Terminates,
     Pre  => Is_Valid (S) and then Is_Drained (S),
     Post => Is_Valid (S) and then Is_Drained (S);

   --  Nothing has come for Quiet milliseconds (0 if that is not known). What waits is shown if that is at least 50, or
   --  400 if a known event seems to have begun; it is not joined with what comes then.
   procedure Pause (S : in out Stream; Quiet : Integer)
   with Always_Terminates, Pre => Is_Valid (S) and then Is_Drained (S), Post => Is_Valid (S);

   --  Data (Next .. Data'Last) has arrived and was not taken yet; Next begins with Data'First.
   --  Found: there is one more row, R. Else all of Data has been taken.
   --  A row uses up bytes: with each, Pending grows by less than what was taken of Data. So the rows come to an end.
   procedure Next_Row (S : in out Stream; Data : Octets.Bytes; Next : in out Positive; R : out Row; Found : out Boolean)
   with
     Always_Terminates,
     Pre  => Is_Valid (S) and then Data'Last < Positive'Last and then Next in Data'First .. Data'Last + 1,
     Post => Is_Valid (S) and then Next in Next'Old .. Data'Last + 1
       and then (if Found then Pending (S) - Pending (S)'Old < Next - Next'Old
                 else Next = Data'Last + 1 and then Is_Drained (S));

private

   Record_Size : constant := 7;                 --  bytes of an event

   --  A row ends after this many bytes, also without a line end
   subtype Run_Length is Natural range 0 .. 160;
   Longest_Run : constant array (Modes) of Run_Length := [Events => 160, Text => 160, Hex => 16];

   --  For a border 1 .. 6 bytes later: how many events in a row fit there, but not where they were read
   Others_Fit : constant := 3;
   type Fits is array (1 .. Record_Size - 1) of Natural range 0 .. Others_Fit;

   type Id_Set is array (Event_Id) of Boolean with Pack;

   --  Buffer (First .. Last) has arrived but is not in a row yet. If Run > 0, it begins with Run bytes that belong to
   --  no event (in the modes Text and Hex: a line that has not ended), fewer than Longest_Run (Mode).
   --  When the stream is drained, these are all bytes; or if Run = 0, they begin with a level and are fewer than
   --  Needed. So the buffer always has room for more.
   --  Before is 255 where there is no event before: that is no level, so no border is found there.
   type Stream is limited record
      Mode      : Modes := Events;
      Known     : Id_Set := [others => False];
      BME280    : Boolean := False;
      At_Border : Boolean := False;             --  it is certain that something begins here
      Ending    : Boolean := False;             --  after a pause: nothing more belongs to what is in the buffer
      Buffer    : Octets.Bytes (1 .. 8192) := [others => 0];
      First     : Positive range 1 .. 8193 := 1;                     --  first byte that is not in a row yet
      Last      : Natural range 0 .. 8192 := 0;
      Run       : Run_Length := 0;              --  bytes from First on that belong to no event
      Before    : Octets.Bytes (1 .. Record_Size - 1) := [others => 255];      --  the end of the event before First
      Fit       : Fits := [others => 0];
   end record;

   function Is_Level (B : Byte) return Boolean is (B <= Levels'Pos (Levels'Last));

   function Waiting (S : Stream) return Integer is (S.Last - S.First + 1);

   --  A run that has not ended is all there is, or an event has begun and is waiting for its end.
   function Is_Waiting (S : Stream) return Boolean is
     (if S.Run > 0 then Waiting (S) = S.Run
      else Waiting (S) = 0 or else (Waiting (S) < Record_Size + 2 and then Is_Level (S.Buffer (S.First))))
   with Pre => S.First <= S.Last + 1;

   --  What is still to be shown after a pause
   function Is_Rest (S : Stream) return Boolean is
     (if S.Run > 0 then Waiting (S) = S.Run
      else Waiting (S) < Record_Size + 2
        and then (if Waiting (S) >= Record_Size then Is_Level (S.Buffer (S.First))))
   with Pre => S.First <= S.Last + 1;

   function Is_Valid (S : Stream) return Boolean is
     (S.First <= S.Last + 1
      and then S.Run <= Waiting (S)
      and then S.Run < Longest_Run (S.Mode)
      and then (for all F of S.Fit => F < Others_Fit)
      and then (if S.Ending then Is_Rest (S)));

   function Is_Drained (S : Stream) return Boolean is
     (S.First <= S.Last + 1 and then not S.Ending and then Is_Waiting (S));

   function Pending (S : Stream) return Natural is (Waiting (S));

end Event_Streams;
