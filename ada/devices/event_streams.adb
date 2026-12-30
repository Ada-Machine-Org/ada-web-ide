--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

package body Event_Streams with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors
   pragma Unevaluated_Use_Of_Old (Allow);

   use Interfaces;

   --  A pause that ends an event or a line, in milliseconds. USB adapters deliver bytes every 16 ms at the latest.
   --  Where an event has clearly begun, the page may just have been busy.
   Short_Pause : constant := 50;
   Long_Pause  : constant := 400;

   procedure Start (S : in out Stream; Mode : Modes; BME280 : Boolean) is
   begin
      S.Mode := Mode;
      S.Known := [others => False];
      S.BME280 := BME280;
      S.At_Border := False;
      S.Ending := False;
      S.First := 1;
      S.Last := 0;
      S.Run := 0;
      S.Before := [others => 255];
      S.Fit := [others => 0];
   end Start;

   procedure Declare_Event (S : in out Stream; Id : Event_Id) is
   begin
      S.Known (Id) := True;
   end Declare_Event;

   ------------
   -- Events --
   ------------

   function To_Id (High, Low : Byte) return Event_Id is (Event_Id (High) * 256 + Event_Id (Low));

   function Is_Known (S : Stream; Id : Event_Id) return Boolean is
     (S.Known (Id) or else (S.BME280 and then Id in BME280_Events));

   --  An event that the source or a crate knows begins here, as far as the bytes are there
   function Known_At (S : Stream; Place : Positive) return Boolean is
     (Place <= S.Last - 2 and then Is_Level (S.Buffer (Place))
      and then Is_Known (S, To_Id (S.Buffer (Place + 1), S.Buffer (Place + 2))));

   procedure Forget_Before (S : in out Stream)
   with
     Pre  => Is_Valid (S),
     Post => Is_Valid (S) and then S.First = S.First'Old and then S.Last = S.Last'Old and then S.Run = S.Run'Old
       and then S.Ending = S.Ending'Old and then S.Mode = S.Mode'Old and then S.Buffer = S.Buffer'Old
   is
   begin
      S.Before := [others => 255];
      S.Fit := [others => 0];
   end Forget_Before;

   --  Moves the 7 bytes at First into a row. They must begin with a level.
   procedure Take_Event (S : in out Stream; R : out Row)
   with
     Pre  => Is_Valid (S) and then S.Run = 0 and then Waiting (S) >= Record_Size
       and then Is_Level (S.Buffer (S.First)),
     Post => Is_Valid (S) and then S.First = S.First'Old + Record_Size and then S.Last = S.Last'Old
       and then S.Ending = S.Ending'Old
   is
      Id    : constant Event_Id := To_Id (S.Buffer (S.First + 1), S.Buffer (S.First + 2));
      Value : Unsigned_32 := 0;
   begin
      for I in 3 .. 6 loop
         Value := Shift_Left (Value, 8) or Unsigned_32 (S.Buffer (S.First + I));
      end loop;
      R :=
        (Kind   => Event,
         Level  => Levels'Val (S.Buffer (S.First)),
         Id     => Id,
         Value  => (if Value < 2**31 then Integer_32 (Value) else -Integer_32 (not Value) - 1),
         BME280 => not S.Known (Id) and then Is_Known (S, Id),
         others => <>);
      S.Before := S.Buffer (S.First + 1 .. S.First + Record_Size - 1);
      S.First := S.First + Record_Size;
   end Take_Event;

   ----------
   -- Runs --
   ----------

   --  How many bytes the character takes that begins at Place, in UTF-8 and up to Last; 0 if it is none that can be
   --  shown
   function Character_Size (B : Octets.Bytes; Place : Positive; Last : Positive) return Natural
   with
     Pre  => B'First = 1 and then B'Last = 8192 and then Place <= Last and then Last <= B'Last,
     Post => Character_Size'Result <= Last - Place + 1
   is
      Head : constant Byte := B (Place);
      Size : constant Natural :=
        (case Head is when 9 | 32 .. 126 => 1, when 16#C2# .. 16#DF# => 2, when 16#E0# .. 16#EF# => 3,
                      when 16#F0# .. 16#F4# => 4, when others => 0);
   begin
      if Size <= 1 then
         return Size;
      elsif Last - Place + 1 < Size or else (for some I in Place + 1 .. Place + Size - 1 => B (I) / 64 /= 2) then
         return 0;
      end if;
      declare
         Next : constant Byte := B (Place + 1);
      begin
         --  longer than needed, half of a pair, beyond Unicode, or a control character
         return (if (Head = 16#C2# and then Next < 16#A0#) or else (Head = 16#E0# and then Next < 16#A0#)
                   or else (Head = 16#ED# and then Next >= 16#A0#) or else (Head = 16#F0# and then Next < 16#90#)
                   or else (Head = 16#F4# and then Next >= 16#90#) then 0 else Size);
      end;
   end Character_Size;

   --  Moves the first Length bytes into a row. In the mode Events: text if they are, else their numbers. In the mode
   --  Text always text, with dots. The line end is left out of a text, but not of the numbers.
   procedure Take_Run (S : in out Stream; Length : Run_Length; R : out Row)
   with
     Pre  => Is_Valid (S) and then Length in 1 .. Waiting (S)
       and then (if S.Ending then Length = Waiting (S)),
     Post => Is_Valid (S) and then S.First = S.First'Old + Length and then S.Last = S.Last'Old and then S.Run = 0
       and then S.Ending = S.Ending'Old
   is
      Digit : constant String := "0123456789ABCDEF";
      Place : Positive := S.First;
      Last  : Natural := S.First + Length - 1;
      Clean : Boolean := True;
      Size  : Natural;
   begin
      if S.Buffer (Last) = 10 then
         Last := Last - 1;
      end if;
      if Last >= S.First and then S.Buffer (Last) = 13 then
         Last := Last - 1;
      end if;
      R := (others => <>);
      while Place <= Last loop
         pragma Loop_Invariant (Place >= S.First and then R.Length = Place - S.First and then R.Length < Length);
         pragma Loop_Variant (Increases => Place);
         Size := Character_Size (S.Buffer, Place, Last);
         if Size = 0 then
            Clean := False;
            Size := 1;
            R.Text (R.Length + 1) := '.';
         else
            for I in 0 .. Size - 1 loop
               R.Text (R.Length + 1 + I) := Character'Val (S.Buffer (Place + I));
            end loop;
         end if;
         R.Length := R.Length + Size;
         Place := Place + Size;
      end loop;
      if S.Mode = Hex or else (S.Mode = Events and then not Clean) then
         R := (Kind => Bytes, Length => 3 * Length - 1, others => <>);
         for I in 0 .. Length - 1 loop
            R.Text (3 * I + 1) := Digit (Natural (S.Buffer (S.First + I) / 16) + 1);
            R.Text (3 * I + 2) := Digit (Natural (S.Buffer (S.First + I) mod 16) + 1);
         end loop;
      end if;
      S.First := S.First + Length;
      S.Run := 0;
      S.At_Border := S.At_Border and then Clean;                --  noise: a byte may have been lost
      Forget_Before (S);
   end Take_Run;

   -------------
   -- Borders --
   -------------

   --  The stream may have begun in the middle of an event: bytes to skip until a known one begins, or 0.
   --  A border can only be seen if the number after it has arrived, see Needed.
   function Skip (S : Stream) return Natural
   with
     Pre  => Is_Valid (S) and then S.First <= S.Last,
     Post => Skip'Result < Record_Size and then Skip'Result <= Waiting (S)
   is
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
   function Needed (S : Stream) return Positive is
     (if S.At_Border or else Known_At (S, S.First) then Record_Size
      elsif Known_At (S, S.First + 1) then Record_Size + 1
      else Record_Size + 2);

   --  The distance of a signed value from 0; its bytes stand at Place, the highest first
   function Magnitude (B : Octets.Bytes; Place : Positive) return Unsigned_32
   with Pre => B'First = 1 and then B'Last = 2 * Record_Size - 1 and then Place <= B'Last - 3
   is
      Sum : constant Unsigned_32 :=
        Shift_Left (Unsigned_32 (B (Place)), 24) or Shift_Left (Unsigned_32 (B (Place + 1)), 16)
        or Shift_Left (Unsigned_32 (B (Place + 2)), 8) or Unsigned_32 (B (Place + 3));
   begin
      return (if B (Place) < 128 then Sum else not Sum + 1);
   end Magnitude;

   --  A byte may have been lost in a stream without pauses. Then events are read in the wrong place from there on:
   --  their numbers are unknown, while known ones begin the same few bytes later each time. Once that has happened
   --  often enough, the answer is how many bytes to skip, else 0. One match proves nothing: a value may contain a small
   --  known number. So the value there must also be nearer to 0 than the one here: read in the wrong place, a value
   --  takes in the number or the level of another event, or loses its highest bytes to it, and mostly gets larger.
   --  Both is the event before without its level, then the one at First, which stands at Both (7). An event that begins
   --  at Both (K) lies completely in it for K in 1 .. 6; it began 7 - K bytes before First, so the next one is K bytes
   --  after First. Fit (K) counts how often in a row a known event stood there with a smaller value, while the
   --  number at First was unknown. A known number at First sets all of them back to 0.
   procedure Compare_Borders (S : in out Stream; Ahead : out Natural)
   with
     Pre  => Is_Valid (S) and then not S.Ending and then Waiting (S) >= Record_Size,
     Post => Ahead < Record_Size and then S.First = S.First'Old and then S.Last = S.Last'Old and then S.Run = S.Run'Old
       and then S.Mode = S.Mode'Old and then not S.Ending and then S.Buffer = S.Buffer'Old
       and then (if Ahead = 0 then Is_Valid (S))
   is
      Both    : constant Octets.Bytes (1 .. 2 * Record_Size - 1) :=
        S.Before & S.Buffer (S.First .. S.First + Record_Size - 1);
      Here    : constant Boolean := Is_Known (S, To_Id (S.Buffer (S.First + 1), S.Buffer (S.First + 2)));
      Present : constant Unsigned_32 := Magnitude (Both, Record_Size + 3);
   begin
      Ahead := 0;
      for K in S.Fit'Range loop
         pragma Loop_Invariant (Ahead < K);
         pragma Loop_Invariant (for all I in K .. S.Fit'Last => S.Fit (I) < Others_Fit);
         pragma Loop_Invariant (if Ahead = 0 then (for all F of S.Fit => F < Others_Fit));
         S.Fit (K) :=
           (if not Here and then Is_Level (Both (K)) and then Magnitude (Both, K + 3) < Present
              and then Is_Known (S, To_Id (Both (K + 1), Both (K + 2)))
            then S.Fit (K) + 1 else 0);
         if S.Fit (K) = Others_Fit and then Ahead = 0 then
            Ahead := K;
         end if;
      end loop;
   end Compare_Borders;

   ----------
   -- Rows --
   ----------

   --  In the mode Events. Bytes that are no level form a run, which ends at the next level, at a line end or when it is
   --  too long. At a level, an event is taken as soon as the bytes Needed are there, unless Skip or Compare_Borders
   --  says that it begins later.
   procedure Find_Event (S : in out Stream; R : out Row; Found : out Boolean)
   with
     Pre  => Is_Valid (S) and then not S.Ending and then S.Mode = Events,
     Post => Is_Valid (S) and then not S.Ending
       and then (if Found then Waiting (S) < Waiting (S)'Old else Is_Drained (S) and then Waiting (S) = Waiting (S)'Old)
   is
      Ahead : Natural;
   begin
      Found := True;
      while S.Run < Waiting (S) loop
         pragma Loop_Invariant (Is_Valid (S) and then not S.Ending and then S.Mode = Events);
         pragma Loop_Invariant (Waiting (S) = Waiting (S)'Loop_Entry);
         pragma Loop_Variant (Increases => S.Run);
         if S.Run = 0 and then Is_Level (S.Buffer (S.First)) then
            exit when Waiting (S) < Needed (S);
            Ahead := Skip (S);
            if Ahead > 0 then
               --  The next call takes the event behind it, or waits until all of it is there.
               Take_Run (S, Ahead, R);
               return;
            end if;
            Compare_Borders (S, Ahead);
            if Ahead > 0 then
               S.Fit := [others => 0];
               Take_Run (S, Ahead, R);
            else
               Take_Event (S, R);
            end if;
            S.At_Border := True;
            return;
         elsif S.Run > 0 and then Is_Level (S.Buffer (S.First + S.Run)) then
            Take_Run (S, S.Run, R);
            return;
         elsif S.Buffer (S.First + S.Run) = 10 or else S.Run + 1 = Longest_Run (Events) then
            Take_Run (S, S.Run + 1, R);
            return;
         end if;
         S.Run := S.Run + 1;
      end loop;
      R := (others => <>);
      Found := False;
   end Find_Event;

   --  In the modes Text and Hex: rows end at a line end (Text) or at their greatest length, also at a pause
   procedure Find_Line (S : in out Stream; R : out Row; Found : out Boolean)
   with
     Pre  => Is_Valid (S) and then not S.Ending and then S.Mode /= Events,
     Post => Is_Valid (S) and then not S.Ending
       and then (if Found then Waiting (S) < Waiting (S)'Old else Is_Drained (S) and then Waiting (S) = Waiting (S)'Old)
   is
   begin
      Found := True;
      while S.Run < Waiting (S) loop
         pragma Loop_Invariant (Is_Valid (S) and then not S.Ending and then S.Mode /= Events);
         pragma Loop_Invariant (Waiting (S) = Waiting (S)'Loop_Entry);
         pragma Loop_Variant (Increases => S.Run);
         if S.Run + 1 = Longest_Run (S.Mode) or else (S.Mode = Text and then S.Buffer (S.First + S.Run) = 10) then
            Take_Run (S, S.Run + 1, R);
            return;
         end if;
         S.Run := S.Run + 1;
      end loop;
      R := (others => <>);
      Found := False;
   end Find_Line;

   procedure Pause (S : in out Stream; Quiet : Integer) is
   begin
      S.Ending := Quiet >=
        (if S.Mode = Events and then S.Run = 0 and then Known_At (S, S.First) then Long_Pause else Short_Pause);
   end Pause;

   --  Fills the buffer. What is left in it goes to its front.
   procedure Take_Data (S : in out Stream; Data : Octets.Bytes; Next : in out Positive)
   with
     Pre  => Is_Valid (S) and then Is_Drained (S) and then Data'Last < Positive'Last
       and then Next in Data'First .. Data'Last,
     Post => Is_Valid (S) and then not S.Ending and then Next in Next'Old + 1 .. Data'Last + 1
       and then Waiting (S) - Waiting (S)'Old = Next - Next'Old
   is
      Left  : constant Natural := Waiting (S);
      Count : constant Positive := Natural'Min (Data'Last - Next + 1, S.Buffer'Last - Left);
   begin
      S.Buffer (1 .. Left) := S.Buffer (S.First .. S.Last);
      S.Buffer (Left + 1 .. Left + Count) := Data (Next .. Next + (Count - 1));
      S.First := 1;
      S.Last := Left + Count;
      Next := Next + Count;
   end Take_Data;

   procedure Next_Row (S : in out Stream; Data : Octets.Bytes; Next : in out Positive; R : out Row; Found : out Boolean)
   is
   begin
      if S.Ending and then S.First <= S.Last then
         --  Show all of it, also an event that is not complete. One that is only waited for more because of Needed.
         if S.Run = 0 and then Waiting (S) >= Record_Size then
            Take_Event (S, R);
         else
            Take_Run (S, Waiting (S), R);
         end if;
         Found := True;
         return;
      elsif S.Ending then
         S.Ending := False;
         S.At_Border := True;
         Forget_Before (S);
      end if;
      loop
         pragma Loop_Invariant (Is_Valid (S) and then not S.Ending and then Next in Next'Loop_Entry .. Data'Last + 1);
         pragma Loop_Invariant (Waiting (S) - Waiting (S)'Loop_Entry = Next - Next'Loop_Entry);
         pragma Loop_Variant (Increases => Next);
         if S.Mode = Events then
            Find_Event (S, R, Found);
         else
            Find_Line (S, R, Found);
         end if;
         exit when Found or else Next > Data'Last;
         Take_Data (S, Data, Next);
      end loop;
   end Next_Row;

end Event_Streams;
