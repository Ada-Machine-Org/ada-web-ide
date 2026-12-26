--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Ordered_Sets;
with Ada.Unchecked_Conversion;
with Bridge; use Bridge;
with Devices.Sessions;
with Interfaces; use Interfaces;

package body Devices.Monitor is

   type Modes is (Events, Text, Hex);
   type Levels is (Error, Warning, Info, Debug, Trace);          --  as in Machine.Log
   type Event_Id is mod 2 ** 16;
   Record_Size : constant := 7;                 --  bytes of an event

   --  A pause that ends an event or a line, in milliseconds. USB adapters deliver bytes every 16 ms at the latest.
   --  Where an event has clearly begun, the page may just have been busy.
   Pause      : constant := 50;
   Long_Pause : constant := 400;

   --  A row ends after this many bytes, also without a line end
   Longest_Run : constant array (Modes) of Positive := [Events => 160, Text => 160, Hex => 16];

   package Id_Sets is new Ada.Containers.Ordered_Sets (Event_Id);

   --  For a border 1 .. 6 bytes later: how many events in a row fit there, but not where they were read
   Others_Fit : constant := 3;
   type Fits is array (1 .. Record_Size - 1) of Natural;

   --  Between two calls of Feed: Buffer (First .. Last) has arrived but is not in a row yet. If Run > 0, these are Run
   --  bytes that belong to no event (in the modes Text and Hex: a line that has not ended), fewer than
   --  Longest_Run (Mode). If Run = 0, they begin with a level and are fewer than Needed. So the buffer always has room
   --  for more.
   --  Before is 255 where there is no event before: that is no level, so no border is found there.
   type Session is limited record
      Mode       : Modes := Events;
      Known      : Id_Sets.Set;
      BME280     : Boolean := False;
      At_Border  : Boolean := False;            --  it is certain that something begins here
      Buffer     : Bytes (1 .. 8192) := [others => 0];
      First      : Positive := 1;               --  first byte that is not in a row yet
      Last       : Natural := 0;
      Run        : Natural := 0;                --  bytes from First on that belong to no event
      Before     : Bytes (1 .. Record_Size - 1) := [others => 255];         --  the end of the event before First
      Fit        : Fits := [others => 0];
   end record;
   type Session_Access is access Session;

   package All_Sessions is new Devices.Sessions (Session, Session_Access);

   function Start (Args : JSON.Value) return Positive is
      S : constant Session_Access := new Session;
      Known : constant JSON.Value := Args.Get ("known");
      Crates : constant JSON.Value := Args.Get ("crates");
   begin
      S.Mode := Modes'Value (Args.Str ("mode", "events"));
      if not Known.Is_Null then
         for I in 1 .. Known.Length loop
            S.Known.Include (Event_Id'Mod (Known.Item (I).Int));
         end loop;
      end if;
      if not Crates.Is_Null then
         S.BME280 := (for some I in 1 .. Crates.Length => Crates.Item (I).Str = "bme280");
      end if;
      return All_Sessions.Add (S);
   end Start;

   procedure Forget (Id : Natural) renames All_Sessions.Forget;

   --  The driver of the BME280 declares its events in its body, which the IDE does not have (bme280.adb of ada-machine)
   function Crate_Event (S : Session; E : Event_Id) return String is
     (if not S.BME280 then ""
      else (case E is
               when 1 => "BME280.Ev_Wrong_Id",
               when 2 => "BME280.Ev_Bus_Fault",
               when 3 => "BME280.Ev_Timed_Out",
               when others => ""));

   function Is_Level (B : Byte) return Boolean is (B <= Levels'Pos (Levels'Last));

   function Event_At (S : Session; Place : Positive) return Event_Id is
     (Event_Id (S.Buffer (Place + 1)) * 256 + Event_Id (S.Buffer (Place + 2)));

   function Is_Known (S : Session; E : Event_Id) return Boolean is
     (S.Known.Contains (E) or else Crate_Event (S, E) /= "");

   --  An event that the source or a crate knows begins here, as far as the bytes are there
   function Known_At (S : Session; Place : Positive) return Boolean is
     (Place + 2 <= S.Last and then Is_Level (S.Buffer (Place))
      and then Is_Known (S, Event_At (S, Place)));

   function Hex_Image (B : Bytes) return String is
      Digit : constant String := "0123456789ABCDEF";
   begin
      return S : String (1 .. 3 * B'Length - 1) := [others => ' '] do
         for I in B'Range loop
            S (3 * (I - B'First) + 1) := Digit (Natural (B (I) / 16) + 1);
            S (3 * (I - B'First) + 2) := Digit (Natural (B (I) mod 16) + 1);
         end loop;
      end return;
   end Hex_Image;

   --  How many bytes the character takes that begins here, in UTF-8; 0 if it is none that can be shown
   function Character_Size (B : Bytes) return Natural is
      Head : constant Byte := B (B'First);
      Size : constant Natural :=
        (case Head is when 9 | 32 .. 126 => 1, when 16#C2# .. 16#DF# => 2, when 16#E0# .. 16#EF# => 3, when 16#F0# .. 16#F4# => 4,
                      when others => 0);
   begin
      if Size <= 1 then
         return Size;
      elsif B'Length < Size or else (for some I in B'First + 1 .. B'First + Size - 1 => B (I) / 64 /= 2) then
         return 0;
      end if;
      declare
         Next : constant Byte := B (B'First + 1);
      begin
         --  longer than needed, half of a pair, beyond Unicode, or a control character
         return (if (Head = 16#C2# and then Next < 16#A0#) or else (Head = 16#E0# and then Next < 16#A0#)
                   or else (Head = 16#ED# and then Next >= 16#A0#) or else (Head = 16#F0# and then Next < 16#90#)
                   or else (Head = 16#F4# and then Next >= 16#90#) then 0 else Size);
      end;
   end Character_Size;

   procedure Forget_Before (S : in out Session) is
   begin
      S.Before := [others => 255];
      S.Fit := [others => 0];
   end Forget_Before;

   --  Moves the first Length bytes into a row. In the mode Events: text if they are, else their numbers. In the mode
   --  Text always text, with dots. The line end is left out of a text, but not of the numbers.
   procedure Add_Run (S : in out Session; Rows : JSON.Value; Length : Positive) is
      R : constant JSON.Value := JSON.New_Object;
      Data : Bytes renames S.Buffer (S.First .. S.First + Length - 1);
      Last : Natural := Data'Last;
      Line : String (1 .. Length);
      Used : Natural := 0;
      Clean : Boolean := True;
      I : Positive := Data'First;
      Size : Natural;
   begin
      if Data (Last) = 10 then
         Last := Last - 1;
      end if;
      if Last >= Data'First and then Data (Last) = 13 then
         Last := Last - 1;
      end if;
      while I <= Last loop
         Size := Character_Size (Data (I .. Last));
         if Size = 0 then
            Clean := False;
            Line (Used + 1) := '.';
            Size := 1;
         else
            Line (Used + 1 .. Used + Size) := To_String (Data (I .. I + Size - 1));
         end if;
         Used := Used + Size;
         I := I + Size;
      end loop;
      if S.Mode = Hex or else (S.Mode = Events and then not Clean) then
         R.Set ("kind", "bytes");
         R.Set ("text", Hex_Image (Data));
      else
         R.Set ("kind", "text");
         R.Set ("text", Line (1 .. Used));
      end if;
      Rows.Append (R);
      S.First := S.First + Length;
      S.Run := 0;
      Forget_Before (S);
      S.At_Border := S.At_Border and then Clean;                --  noise: a byte may have been lost
   end Add_Run;

   --  Nothing more belongs to what has arrived: show all of it, also an event that is not complete
   procedure Flush (S : in out Session; Rows : JSON.Value) is
   begin
      while S.First <= S.Last loop
         Add_Run (S, Rows, Natural'Min (Longest_Run (S.Mode), S.Last - S.First + 1));
      end loop;
   end Flush;

   function To_Signed is new Ada.Unchecked_Conversion (Unsigned_32, Integer_32);

   --  Moves the 7 bytes at First into a row. They must be there and begin with a level.
   procedure Add_Event (S : in out Session; Rows : JSON.Value) is
      R : constant JSON.Value := JSON.New_Object;
      E : constant Event_Id := Event_At (S, S.First);
      Value : Unsigned_32 := 0;
      Image : constant String := Levels'Val (S.Buffer (S.First))'Image;
   begin
      for I in 3 .. 6 loop
         Value := Shift_Left (Value, 8) or Unsigned_32 (S.Buffer (S.First + I));
      end loop;
      R.Set ("kind", "event");
      R.Set ("level", Image (1) & [for C of Image (2 .. Image'Last) => Character'Val (Character'Pos (C) + 32)]);
      R.Set ("event", Integer (E));
      R.Set ("value", Integer (To_Signed (Value)));
      if not S.Known.Contains (E) and then Crate_Event (S, E) /= "" then
         R.Set ("name", Crate_Event (S, E));
      end if;
      Rows.Append (R);
      S.Before := S.Buffer (S.First + 1 .. S.First + Record_Size - 1);
      S.First := S.First + Record_Size;
   end Add_Event;

   --  The stream may have begun in the middle of an event: bytes to skip until a known one begins, or 0.
   --  A border can only be seen if the number after it has arrived, see Needed.
   function Skip (S : Session) return Natural is
   begin
      if not S.At_Border and then not Known_At (S, S.First) then
         for K in 1 .. Record_Size - 1 loop
            if Known_At (S, S.First + K) then
               return K;
            end if;
         end loop;
      end if;
      return 0;
   end Skip;

   --  How many bytes have to be there to tell what begins at First. Without a border, Skip has to see the number of an
   --  event that begins up to 6 bytes later, which takes 9 bytes. If a known one begins at the next byte, 8 are enough:
   --  Skip finds that one first, and it is complete then.
   function Needed (S : Session) return Positive is
     (if S.At_Border or else Known_At (S, S.First) then Record_Size
      elsif Known_At (S, S.First + 1) then Record_Size + 1
      else Record_Size + 2);

   --  A byte may have been lost in a stream without pauses. Then events are read in the wrong place from there on:
   --  their numbers are unknown, while known ones begin the same few bytes later each time. Once that has happened
   --  often enough, the answer is how many bytes to skip, else 0. One match proves nothing: a value may contain a small
   --  known number. So the value there must also be nearer to 0 than the one here: read in the wrong place, a value
   --  takes in the number or the level of another event, or loses its highest bytes to it, and mostly gets larger.
   --  Both is the event before without its level, then the one at First, which stands at Both (7). An event that begins
   --  at Both (K) lies completely in it for K in 1 .. 6; it began 7 - K bytes before First, so the next one is K bytes
   --  after First. Fit (K) counts how often in a row a known event stood there with a smaller value, while the
   --  number at First was unknown. A known number at First sets all of them back to 0.
   procedure Compare_Borders (S : in out Session; Ahead : out Natural) is
      Both : constant Bytes (1 .. 2 * Record_Size - 1) := S.Before & S.Buffer (S.First .. S.First + Record_Size - 1);
      Here : constant Boolean := Is_Known (S, Event_At (S, S.First));

      --  The distance of a signed value from 0
      function Magnitude (Value : Bytes) return Unsigned_32 is
         Sum : Unsigned_32 := 0;
      begin
         for B of Value loop
            Sum := Shift_Left (Sum, 8) or Unsigned_32 (B);
         end loop;
         return (if Value (Value'First) < 128 then Sum else not Sum + 1);
      end Magnitude;

      Present : constant Unsigned_32 := Magnitude (Both (Record_Size + 3 .. Both'Last));
   begin
      Ahead := 0;
      for K in S.Fit'Range loop
         S.Fit (K) :=
           (if not Here and then Is_Level (Both (K)) and then Magnitude (Both (K + 3 .. K + 6)) < Present
              and then Is_Known (S, Event_Id (Both (K + 1)) * 256 + Event_Id (Both (K + 2)))
            then S.Fit (K) + 1 else 0);
         if S.Fit (K) = Others_Fit and then Ahead = 0 then
            Ahead := K;
         end if;
      end loop;
   end Compare_Borders;

   --  Bytes that are no level form a run, which ends at the next level, at a line end or when it is too long. At a
   --  level, an event is taken as soon as the bytes Needed are there, unless Skip or Compare_Borders says that it
   --  begins later.
   procedure Take_Events (S : in out Session; Rows : JSON.Value) is
      Place : Positive;
      Ahead : Natural;
   begin
      loop
         Place := S.First + S.Run;
         exit when Place > S.Last;
         if S.Run > 0 or else not Is_Level (S.Buffer (Place)) then
            if S.Run > 0 and then Is_Level (S.Buffer (Place)) then
               Add_Run (S, Rows, S.Run);
            else
               S.Run := S.Run + 1;
               if S.Buffer (Place) = 10 or else S.Run = Longest_Run (Events) then
                  Add_Run (S, Rows, S.Run);
               end if;
            end if;
         else
            exit when S.Last - S.First + 1 < Needed (S);
            Ahead := Skip (S);
            if Ahead > 0 then
               Add_Run (S, Rows, Ahead);
            end if;
            exit when S.Last - S.First + 1 < Record_Size;
            Compare_Borders (S, Ahead);
            if Ahead > 0 then
               Add_Run (S, Rows, Ahead);
            else
               Add_Event (S, Rows);
            end if;
            S.At_Border := True;
         end if;
      end loop;
   end Take_Events;

   --  The modes Text and Hex: rows end at a line end (Text) or at their greatest length; Feed also ends them at a pause
   procedure Take_Lines (S : in out Session; Rows : JSON.Value) is
   begin
      while S.First + S.Run <= S.Last loop
         S.Run := S.Run + 1;
         if S.Run = Longest_Run (S.Mode) or else (S.Mode = Text and then S.Buffer (S.First + S.Run - 1) = 10) then
            Add_Run (S, Rows, S.Run);
         end if;
      end loop;
   end Take_Lines;

   function Feed (Id : Natural; Quiet : Integer; Data : Bytes) return JSON.Value is
      S : Session renames All_Sessions.Get (Id).all;
      Rows : constant JSON.Value := JSON.New_Array;
      Next : Positive := Data'First;
      Count : Natural;
   begin
      if Quiet >= (if S.Mode = Events and then S.Run = 0 and then Known_At (S, S.First) then Long_Pause else Pause) then
         if S.Run = 0 and then S.Last - S.First + 1 >= Record_Size then
            Add_Event (S, Rows);                --  complete, and only waited for more because of Needed
         end if;
         Flush (S, Rows);
         Forget_Before (S);
         S.At_Border := True;
      end if;
      while Next <= Data'Last loop
         --  what is left of the buffer goes to its front
         S.Buffer (1 .. S.Last - S.First + 1) := S.Buffer (S.First .. S.Last);
         S.Last := S.Last - S.First + 1;
         S.First := 1;
         Count := Natural'Min (Data'Last - Next + 1, S.Buffer'Last - S.Last);
         S.Buffer (S.Last + 1 .. S.Last + Count) := Data (Next .. Next + Count - 1);
         S.Last := S.Last + Count;
         Next := Next + Count;
         if S.Mode = Events then
            Take_Events (S, Rows);
         else
            Take_Lines (S, Rows);
         end if;
      end loop;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("rows", Rows);
         R.Set ("pending", S.Last - S.First + 1);
      end return;
   end Feed;

end Devices.Monitor;
