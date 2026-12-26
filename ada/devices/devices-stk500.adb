--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Unchecked_Deallocation;
with Bridge; use Bridge;
with Devices.Sessions;

package body Devices.STK500 is

   --  Codes of STK500 version 1 (Atmel, application note AVR061)
   In_Sync : constant Byte := 16#14#;
   Ok      : constant Byte := 16#10#;
   Space   : constant Byte := 16#20#;           --  ends each command
   Uno     : constant Bytes := [16#1E#, 16#95#, 16#0F#];

   --  "Jump to myself". While the others are written, the first page holds only this, so that a program that arrived
   --  in part never runs. The bootloader starts at a reset in any case.
   Stay : constant Bytes (1 .. Page_Size) := [for I in 1 .. Page_Size => (if I mod 2 = 1 then 16#FF# else 16#CF#)];

   --  What was asked for last, and so what the next event answers. The usual way is
   --     Unload, Press, Syncing, Echoes, Signature, Enter; for each page Address and Program or Read_Back; Leave.
   --  Press: the lines that reset the board were just set. Echoes: a pause in which late answers to repeated sync
   --  commands arrive and are thrown away, so that they are not taken for the answer to the next command.
   type States is
     (Unload, Press, Syncing, Echoes, Signature, Enter,         --  connecting
      Address, Program, Read_Back, Leave,
      Guard_Address, Guard);                                    --  putting Stay back after a damaged first page

   --  The pages in the order in which things happen to them. An image of one page needs no Block_First:
   --  it begins with Write_First.
   type Phases is (Block_First, Write_Rest, Compare_Rest, Write_First, Compare_First);

   type Session is limited record
      Image    : Bytes_Access;                  --  whole pages
      Pages    : Positive := 1;
      State    : States := Unload;
      Phase    : Phases := Block_First;
      Page     : Natural := 0;                  --  from 0 on
      Old      : Boolean := False;              --  talking to the older bootloader
      Tries    : Natural := 0;                  --  resets without an answer
      Attempt  : Natural := 0;                  --  sync commands since the reset
      Restarts : Natural := 0;                  --  after the connection was there and got lost
      Touched  : Boolean := False;              --  the program that was there is gone
      Whole    : Boolean := False;              --  all of the new one may be there, so it may run
      Got      : Bytes (1 .. 256) := [others => 0];     --  the answer so far: Got (1 .. Count)
      Count    : Natural := 0;
      At_Most  : Natural := 0;                  --  the highest progress told so far, kept when an upload starts anew
   end record;
   type Session_Access is access Session;

   package All_Sessions is new Devices.Sessions (Session, Session_Access);

   Max_Tries    : constant := 6;                --  three for each bootloader, until it is known which one is there
   Max_Restarts : constant := 2;

   function Start (Image : Bytes) return Positive is
      S : constant Session_Access := new Session;
   begin
      S.Pages := Positive'Max (1, (Image'Length + Page_Size - 1) / Page_Size);
      S.Image := new Bytes (1 .. S.Pages * Page_Size);
      S.Image.all := [others => 16#FF#];
      S.Image (1 .. Image'Length) := Image;
      return All_Sessions.Add (S);
   end Start;

   procedure Forget (Id : Natural) is
      procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);
   begin
      Free (All_Sessions.Get (Id).Image);
      All_Sessions.Forget (Id);
   end Forget;

   --  What the present page has to contain
   function Page (S : Session) return Bytes is
     (if S.Phase = Block_First then Stay else S.Image (S.Page * Page_Size + 1 .. (S.Page + 1) * Page_Size));

   function Failed (Title, Message : String) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         declare
            E : constant JSON.Value := JSON.New_Object;
         begin
            E.Set ("title", Title);
            E.Set ("message", Message);
            R.Set ("error", E);
         end;
      end return;
   end Failed;

   function Hex (B : Byte) return String is
      Digit : constant String := "0123456789ABCDEF";
   begin
      return [Digit (Natural (B / 16) + 1), Digit (Natural (B mod 16) + 1)];
   end Hex;

   --  What is said when a program that was there has been overwritten
   function Gone (S : Session) return String is
     (if not S.Touched then ""
      elsif S.Whole then " The new program may be on it already, but it has not passed the comparison."
      else " The program that was on it is gone, so it does nothing until an upload succeeds.");

   --  Done counts pages written and pages compared, of 2 * Pages, and the start as one more
   procedure Progress (S : in out Session; R : JSON.Value; Step : String; Done : Natural) is
   begin
      S.At_Most := Natural'Max (S.At_Most, Natural'Min (1000, 1000 * Done / (2 * S.Pages + 1)));
      R.Set ("step", Step);
      R.Set ("at", S.At_Most);
   end Progress;

   procedure Tell_Progress (S : in out Session; R : JSON.Value) is
   begin
      case S.Phase is
         when Block_First   => Progress (S, R, "Write", 0);
         when Write_Rest    => Progress (S, R, "Write", S.Page);
         when Compare_Rest  => Progress (S, R, "Compare", S.Pages - 1 + S.Page);
         when Write_First   => Progress (S, R, "Write", 2 * S.Pages - 1);
         when Compare_First => Progress (S, R, "Compare", 2 * S.Pages);
      end case;
   end Tell_Progress;

   --  Send a command, then wait for its answer
   function Command (S : in out Session; State : States; Data : Bytes; Wait : Positive := 1000) return JSON.Value is
   begin
      S.State := State;
      S.Count := 0;
      Answer (Data);
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("wait", Wait);
         if State = Address then
            Tell_Progress (S, R);
         elsif State = Leave then
            Progress (S, R, "Start", 2 * S.Pages + 1);
         end if;
      end return;
   end Command;

   --  A reset: the rising charge of a capacitor on DTR pulls the reset pin low for a moment. So let it unload first.
   function Reset (S : in out Session) return JSON.Value is
   begin
      S.State := Unload;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("baud", (if S.Old then 57_600 else 115_200));
         R.Set ("signals", False);
         R.Set ("pause", 250);
         Progress (S, R, "Connect", 0);
      end return;
   end Reset;

   function Sync (S : in out Session) return JSON.Value is
   begin
      S.Attempt := S.Attempt + 1;

      --  optiboot blinks for 0.4 s before it listens. Only two bytes wait for it, so do not send more until then.
      return Command (S, Syncing, [16#30#, Space], Wait => (if S.Attempt = 1 then 500 else 300));
   end Sync;

   --  The address counts words of 2 bytes, low byte first
   function Load_Address (S : in out Session; State : States := Address) return JSON.Value is
      Words : constant Natural := (if State = Guard_Address then 0 else S.Page * Page_Size / 2);
   begin
      return Command (S, State, [16#55#, Byte (Words mod 256), Byte (Words / 256), Space]);
   end Load_Address;

   --  The size has its high byte first, unlike the address. F stands for flash.
   function Program_Page (S : in out Session; State : States; Data : Bytes) return JSON.Value is
     (Command (S, State, [16#64#, 0, Page_Size, Character'Pos ('F')] & Data & Space));

   --  The Uno was there, but did not answer as it should. The upload then begins again from the reset, and after
   --  Enter from the first page, so nothing has to be known about what was lost.
   function Lost (S : in out Session; Why : String) return JSON.Value is
   begin
      if S.Restarts < Max_Restarts then
         S.Restarts := S.Restarts + 1;
         S.Tries := 0;
         return Reset (S);
      end if;
      return Failed ("The upload stopped", Why & " Check the cable, then try again." & Gone (S));
   end Lost;

   --  After a page is written or compared: the next one, or the next phase
   function Go_On (S : in out Session) return JSON.Value is
   begin
      case S.Phase is
         when Block_First =>
            S.Phase := Write_Rest;
            S.Page := 1;
         when Write_Rest | Compare_Rest =>
            S.Page := S.Page + 1;
            if S.Page = S.Pages then
               S.Phase := Phases'Succ (S.Phase);
               S.Page := (if S.Phase = Compare_Rest then 1 else 0);
            end if;
         when Write_First =>
            S.Phase := Compare_First;
         when Compare_First =>
            return Command (S, Leave, [Character'Pos ('Q'), Space], Wait => 500);
      end case;
      return Load_Address (S);
   end Go_On;

   Damaged : constant String := "The program did not arrive intact";

   function Damage (S : Session) return JSON.Value is
     (Failed (Damaged, "What the Uno holds differs from what was sent, so it was not started. Try again. "
              & "If it stays like this, its flash memory may be worn out." & Gone (S)));

   --  The complete answer to a command is there. Inner is what stands between In_Sync and Ok.
   --  Touched and Whole are set before a page is sent, not when it is acknowledged: if the answer gets lost, the page
   --  may have been written all the same.
   function Answered (S : in out Session) return JSON.Value is
      Inner : Bytes renames S.Got (2 .. S.Count - 1);
   begin
      case S.State is
         when Signature =>
            if Inner /= Uno then
               return Failed ("This is not an Uno", "The board says its chip is " & Hex (Inner (2)) & " " & Hex (Inner (3))
                              & " " & Hex (Inner (4)) & ". The Uno has an ATmega328P, which is 1E 95 0F. Nothing was written.");
            elsif S.Old and then S.Pages * Page_Size > Old_Room then
               return Failed ("The program is too large", "This board has the older bootloader, which leaves"
                              & Integer'Image (Old_Room) & " bytes. The program needs" & Integer'Image (S.Pages * Page_Size)
                              & ". Nothing was written.");
            end if;
            return Command (S, Enter, [Character'Pos ('P'), Space]);
         when Enter =>
            S.Page := 0;
            S.Phase := (if S.Pages = 1 then Write_First else Block_First);
            return Load_Address (S);
         when Address =>
            if S.Phase in Compare_Rest | Compare_First then
               return Command (S, Read_Back, [16#74#, 0, Page_Size, Character'Pos ('F'), Space]);
            end if;
            S.Touched := True;
            S.Whole := S.Whole or else S.Phase = Write_First;
            return Program_Page (S, Program, Page (S));
         when Program =>
            if S.Phase = Block_First then
               S.Whole := False;
            end if;
            return Go_On (S);
         when Read_Back =>
            if Inner = Page (S) then
               return Go_On (S);
            end if;
            return (if S.Phase = Compare_First then Load_Address (S, Guard_Address) else Damage (S));
         when Guard_Address =>
            return Program_Page (S, Guard, Stay);
         when Guard =>
            S.Whole := False;
            return Damage (S);
         when Leave =>
            return R : constant JSON.Value := JSON.New_Object do
               R.Set ("done", True);
            end return;
         when Unload | Press | Syncing | Echoes =>
            raise Program_Error;
      end case;
   end Answered;

   --  Length of an answer, with In_Sync and Ok
   function Expected (State : States) return Positive is
     (case State is when Signature => 5, when Read_Back => Page_Size + 2, when others => 2);

   function Next (Id : Natural; Event : String; Data : Bytes) return JSON.Value is
      S : Session renames All_Sessions.Get (Id).all;
      Take : Natural;
   begin
      if Event = "start" then
         if S.Pages * Page_Size > Room then
            return Failed ("The program is too large", "It needs" & Integer'Image (S.Pages * Page_Size)
                           & " bytes, and the flash memory of the Uno has room for" & Integer'Image (Room) & ".");
         end if;
         return Reset (S);
      elsif Event = "data" then
         Take := Natural'Min (Data'Length, S.Got'Last - S.Count);
         S.Got (S.Count + 1 .. S.Count + Take) := Data (Data'First .. Data'First + Take - 1);
         S.Count := S.Count + Take;
      end if;

      case S.State is
         when Unload =>
            S.State := Press;
            return R : constant JSON.Value := JSON.New_Object do
               R.Set ("signals", True);
               R.Set ("pause", 50);
            end return;
         when Press =>
            S.Attempt := 0;
            return Sync (S);
         when Syncing =>
            --  The program that ran before may still have something to say. So look for the answer anywhere.
            if (for some I in 1 .. S.Count - 1 => S.Got (I) = In_Sync and then S.Got (I + 1) = Ok) then
               S.State := Echoes;
               return R : constant JSON.Value := JSON.New_Object do
                  R.Set ("pause", 40);
               end return;
            elsif Event = "data" and then S.Count < S.Got'Last then
               return R : constant JSON.Value := JSON.New_Object do
                  R.Set ("wait", 100);
               end return;
            elsif S.Attempt < 3 then
               return Sync (S);
            end if;
            S.Tries := S.Tries + 1;
            if S.Tries < Max_Tries then
               if not S.Touched then
                  --  once something was written, it is known which bootloader there is
                  S.Old := not S.Old;
               end if;
               return Reset (S);
            end if;
            return (if S.Touched then Failed ("The upload stopped", "The Uno no longer answers. Check the cable, then try again."
                                              & Gone (S))
                    else Failed ("The Uno does not answer", "Its bootloader did not react on this port. Check that this is the port "
                                 & "of the Uno, and that nothing is connected to pins 0 and 1. Then try again."));
         when Echoes =>
            return Command (S, Signature, [Character'Pos ('u'), Space]);
         when Leave =>
            --  It may restart before its answer is through
            if Event = "quiet" or else S.Count >= 2 then
               return Answered (S);
            end if;
            return R : constant JSON.Value := JSON.New_Object do
               R.Set ("wait", 100);
            end return;
         when others =>
            if S.Count > 0 and then S.Got (1) /= In_Sync then
               return Lost (S, "The Uno gave a wrong answer.");
            elsif S.Count >= Expected (S.State) then
               return (if S.Count = Expected (S.State) and then S.Got (S.Count) = Ok then Answered (S)
                       else Lost (S, "The Uno gave a wrong answer."));
            elsif Event = "quiet" then
               return Lost (S, "The Uno no longer answers.");
            end if;
            return R : constant JSON.Value := JSON.New_Object do
               R.Set ("wait", 1000);
            end return;
      end case;
   end Next;

end Devices.STK500;
