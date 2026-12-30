--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

package body STK500_Uploads with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   --  Codes of STK500 version 1 (Atmel, application note AVR061)
   In_Sync : constant Byte := 16#14#;
   Ok      : constant Byte := 16#10#;
   Space   : constant Byte := 16#20#;           --  ends each command
   Uno     : constant Bytes := [16#1E#, 16#95#, 16#0F#];

   --  "Jump to myself". While the others are written, the first page holds only this, so that a program that arrived
   --  in part never runs. The bootloader starts at a reset in any case.
   Stay : constant Bytes (1 .. Page_Size) := [for I in 1 .. Page_Size => (if I mod 2 = 1 then 16#FF# else 16#CF#)];

   --  What Next can rely on once the size was looked at
   function Is_Ready (U : Upload) return Boolean is (Is_Valid (U) and then Fits (U));

   procedure Load (U : in out Upload; Image : Bytes) is
   begin
      U.Image := [others => 16#FF#];
      U.Image (1 .. Image'Length) := Image;
      U.Page := 0;
      U.Phase := (if Pages (U) = 1 then Write_First else Block_First);
   end Load;

   --  What the present page has to contain
   function Page (U : Upload) return Bytes is
     (if U.Phase = Block_First then Stay else U.Image (U.Page * Page_Size + 1 .. (U.Page + 1) * Page_Size))
   with Pre => Is_Ready (U), Post => Page'Result'Length = Page_Size;

   -----------
   -- Steps --
   -----------

   --  Chip matters only with Other_Chip.
   procedure Fail (U : Upload; Kind : Kinds; R : out Step; Chip : Bytes := [0, 0, 0])
   with Pre => Chip'Length = 3
   is
   begin
      R := (Why    => (Kind => Kind,
                       Left => (if not U.Touched then Untouched elsif U.Whole then Maybe_Replaced else Overwritten),
                       Chip => Chip),
            others => <>);
   end Fail;

   --  Done counts pages written and pages compared, of 2 * Pages, and the start as one more
   procedure Tell (U : in out Upload; R : in out Step; Stage : Stages; Done : Natural)
   with Pre => Is_Ready (U) and then Done <= 2 * Pages (U) + 1, Post => Is_Ready (U)
   is
   begin
      U.At_Most := Natural'Max (U.At_Most, 1000 * Done / (2 * Pages (U) + 1));
      R.Stage := Stage;
      R.Progress := U.At_Most;
   end Tell;

   procedure Tell_Progress (U : in out Upload; R : in out Step)
   with Pre => Is_Ready (U), Post => Is_Ready (U)
   is
   begin
      case U.Phase is
         when Block_First   => Tell (U, R, Write, 0);
         when Write_Rest    => Tell (U, R, Write, U.Page);
         when Compare_Rest  => Tell (U, R, Compare, Pages (U) - 1 + U.Page);
         when Write_First   => Tell (U, R, Write, 2 * Pages (U) - 1);
         when Compare_First => Tell (U, R, Compare, 2 * Pages (U));
      end case;
   end Tell_Progress;

   --  Send a command, then wait for its answer
   procedure Command (U : in out Upload; State : States; Data : Bytes; R : out Step; Wait : Positive := 1000)
   with Pre => Is_Ready (U) and then Data'Length <= Max_Packet, Post => Is_Ready (U)
   is
   begin
      U.State := State;
      U.Count := 0;
      R := (Length => Data'Length, Wait => Wait, others => <>);
      R.Packet (1 .. Data'Length) := Data;
      if State = Address then
         Tell_Progress (U, R);
      elsif State = Leave then
         Tell (U, R, Start, 2 * Pages (U) + 1);
      end if;
   end Command;

   --  A reset: the rising charge of a capacitor on DTR pulls the reset pin low for a moment. So let it unload first.
   procedure Reset (U : in out Upload; R : out Step)
   with Pre => Is_Ready (U), Post => Is_Ready (U)
   is
   begin
      U.State := Unload;
      R := (Baud => (if U.Old then 57_600 else 115_200), Signals => Low, Pause => 250, others => <>);
      Tell (U, R, Connect, 0);
   end Reset;

   procedure Sync (U : in out Upload; R : out Step)
   with Pre => Is_Ready (U) and then U.Attempt < Max_Attempts, Post => Is_Ready (U)
   is
   begin
      U.Attempt := U.Attempt + 1;

      --  optiboot blinks for 0.4 s before it listens. Only two bytes wait for it, so do not send more until then.
      Command (U, Syncing, [16#30#, Space], R, Wait => (if U.Attempt = 1 then 500 else 300));
   end Sync;

   --  The address counts words of 2 bytes, low byte first
   procedure Load_Address (U : in out Upload; R : out Step; State : States := Address)
   with Pre => Is_Ready (U), Post => Is_Ready (U)
   is
      Words : constant Natural := (if State = Guard_Address then 0 else U.Page * Page_Size / 2);
   begin
      Command (U, State, [16#55#, Byte (Words mod 256), Byte (Words / 256), Space], R);
   end Load_Address;

   --  The size has its high byte first, unlike the address. F stands for flash.
   procedure Program_Page (U : in out Upload; State : States; Data : Bytes; R : out Step)
   with Pre => Is_Ready (U) and then Data'Length = Page_Size, Post => Is_Ready (U)
   is
   begin
      Command (U, State, [16#64#, 0, Page_Size, Character'Pos ('F')] & Data & Space, R);
   end Program_Page;

   --  The Uno was there, but did not answer as it should. The upload then begins again from the reset, and after
   --  Enter from the first page, so nothing has to be known about what was lost.
   procedure Lose (U : in out Upload; Kind : Kinds; R : out Step)
   with Pre => Is_Ready (U), Post => Is_Ready (U)
   is
   begin
      if U.Restarts < Max_Restarts then
         U.Restarts := U.Restarts + 1;
         U.Tries := 0;
         Reset (U, R);
      else
         Fail (U, Kind, R);
      end if;
   end Lose;

   -------------
   -- Answers --
   -------------

   --  After a page is written or compared: the next one, or the next phase
   procedure Go_On (U : in out Upload; R : out Step)
   with Pre => Is_Ready (U), Post => Is_Ready (U)
   is
   begin
      case U.Phase is
         when Block_First =>
            U.Phase := Write_Rest;
            U.Page := 1;
         when Write_Rest | Compare_Rest =>
            if U.Page + 1 < Pages (U) then
               U.Page := U.Page + 1;
            elsif U.Phase = Write_Rest then
               U.Phase := Compare_Rest;
               U.Page := 1;
            else
               U.Phase := Write_First;
               U.Page := 0;
            end if;
         when Write_First =>
            U.Phase := Compare_First;
         when Compare_First =>
            Command (U, Leave, [Character'Pos ('Q'), Space], R, Wait => 500);
            return;
      end case;
      Load_Address (U, R);
   end Go_On;

   subtype Asking_States is States range Signature .. Guard;         --  in which a command waits for its answer

   --  Length of an answer, with In_Sync and Ok
   function Expected (State : States) return Positive is
     (case State is when Signature => 5, when Read_Back => Page_Size + 2, when others => 2);

   --  The complete answer to a command is there, or nothing came after Leave. What the command was for stands between
   --  In_Sync and Ok.
   --  Touched and Whole are set before a page is sent, not when it is acknowledged: if the answer gets lost, the page
   --  may have been written all the same.
   procedure Take_Answer (U : in out Upload; R : out Step)
   with
     Pre  => Is_Ready (U) and then U.State in Asking_States
       and then (U.State = Leave or else U.Count = Expected (U.State)),
     Post => Is_Ready (U)
   is
   begin
      case Asking_States'(U.State) is
         when Signature =>
            if U.Got (2 .. 4) /= Uno then
               Fail (U, Other_Chip, R, Chip => U.Got (2 .. 4));
            elsif U.Old and then U.Size > Old_Room then
               Fail (U, Too_Large_For_Old, R);
            else
               Command (U, Enter, [Character'Pos ('P'), Space], R);
            end if;
         when Enter =>
            U.Page := 0;
            U.Phase := (if Pages (U) = 1 then Write_First else Block_First);
            Load_Address (U, R);
         when Address =>
            if U.Phase in Compare_Rest | Compare_First then
               Command (U, Read_Back, [16#74#, 0, Page_Size, Character'Pos ('F'), Space], R);
            else
               U.Touched := True;
               U.Whole := U.Whole or else U.Phase = Write_First;
               Program_Page (U, Program, Page (U), R);
            end if;
         when Program =>
            if U.Phase = Block_First then
               U.Whole := False;
            end if;
            Go_On (U, R);
         when Read_Back =>
            if U.Got (2 .. Page_Size + 1) = Page (U) then
               Go_On (U, R);
            elsif U.Phase = Compare_First then
               Load_Address (U, R, Guard_Address);
            else
               Fail (U, Damaged, R);
            end if;
         when Guard_Address =>
            Program_Page (U, Guard, Stay, R);
         when Guard =>
            U.Whole := False;
            Fail (U, Damaged, R);
         when Leave =>
            R := (Done => True, others => <>);
      end case;
   end Take_Answer;

   ----------
   -- Next --
   ----------

   procedure Next (U : in out Upload; Event : Events; Received : Bytes; R : out Step) is
      Take : Natural;
   begin
      if not Fits (U) then
         Fail (U, Too_Large, R);
         return;
      elsif Event = Start then
         Reset (U, R);
         return;
      elsif Event = Data then
         Take := Natural'Min (Received'Length, U.Got'Last - U.Count);
         U.Got (U.Count + 1 .. U.Count + Take) := Received (Received'First .. Received'First + (Take - 1));
         U.Count := U.Count + Take;
      end if;

      case U.State is
         when Unload =>
            U.State := Press;
            R := (Signals => High, Pause => 50, others => <>);
         when Press =>
            U.Attempt := 0;
            Sync (U, R);
         when Syncing =>
            --  The program that ran before may still have something to say. So look for the answer anywhere.
            if (for some I in 1 .. U.Count - 1 => U.Got (I) = In_Sync and then U.Got (I + 1) = Ok) then
               U.State := Echoes;
               R := (Pause => 40, others => <>);
            elsif Event = Data and then U.Count < U.Got'Last then
               R := (Wait => 100, others => <>);
            elsif U.Attempt < Max_Attempts then
               Sync (U, R);
            elsif U.Tries < Max_Tries - 1 then
               U.Tries := U.Tries + 1;
               if not U.Touched then
                  --  once something was written, it is known which bootloader there is
                  U.Old := not U.Old;
               end if;
               Reset (U, R);
            else
               Fail (U, (if U.Touched then Silent else Never_Answered), R);
            end if;
         when Echoes =>
            Command (U, Signature, [Character'Pos ('u'), Space], R);
         when Leave =>
            --  It may restart before its answer is through
            if Event = Quiet or else U.Count >= 2 then
               Take_Answer (U, R);
            else
               R := (Wait => 100, others => <>);
            end if;
         when others =>
            if U.Count > 0 and then U.Got (1) /= In_Sync then
               Lose (U, Wrong_Answer, R);
            elsif U.Count >= Expected (U.State) then
               if U.Count = Expected (U.State) and then U.Got (U.Count) = Ok then
                  Take_Answer (U, R);
               else
                  Lose (U, Wrong_Answer, R);
               end if;
            elsif Event = Quiet then
               Lose (U, Silent, R);
            else
               R := (Wait => 1000, others => <>);
            end if;
      end case;
   end Next;

end STK500_Uploads;
