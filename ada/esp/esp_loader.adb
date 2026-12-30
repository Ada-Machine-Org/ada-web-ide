--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Fixed;
with Interfaces; use Interfaces;
with Esp_Digests;
with Esp_Image;

package body Esp_Loader with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   Code : constant array (Commands) of Byte :=
     [Flash_Begin => 16#02#, Flash_Data => 16#03#, Sync => 16#08#, Write_Reg => 16#09#,
      Set_Params => 16#0B#, Attach => 16#0D#, Flash_MD5 => 16#13#, Security_Info => 16#14#];

   type Register_Write is record
      Address, Value, Mask : Unsigned_32;
   end record;

   --  On the chip's own USB port, the watchdogs of the program that ran before keep running in the loader.
   Watchdogs : constant array (1 .. Register_Writes) of Register_Write :=
     [(16#6000_80A8#, 16#50D8_3AA1#, 16#FFFF_FFFF#),       --  lift the write protection of the RTC watchdog
      (16#6000_8090#, 0,             16#FFFF_FFFF#),       --  stop it
      (16#6000_80A8#, 0,             16#FFFF_FFFF#),

      --  The same for the super watchdog, which can only be told to feed itself
      (16#6000_80B0#, 16#8F1D_312A#, 16#FFFF_FFFF#),
      (16#6000_80AC#, 16#8000_0000#, 16#8000_0000#),
      (16#6000_80B0#, 0,             16#FFFF_FFFF#)];

   subtype Running_Phases is Phases range Greet .. Restart;
   subtype Asking_Phases is Phases range Greet .. Erase_Again;       --  in which a command waits for its answer

   -----------
   -- Steps --
   -----------

   function Stage (Phase : Phases) return Stages is
     (case Phase is
         when Idle | Greet | Identify | Calm_Watchdogs | Attach_Flash | Describe_Flash => Connect,
         when Erase_First | Begin_Rest | Begin_First | Erase_Again => Erase,
         when Write_Rest | Write_First => Write,
         when Compare_Rest | Compare_First => Compare,
         when Restart => Start);

   --  A step without lines and bytes. The progress counts blocks written; erasing and comparing count nothing.
   function New_Step (U : Upload; State : States := Go; Wait : Natural := 0) return Step
   is
     (State  => State,
      Stage  => Stage (U.Phase),
      Sent   =>
        (case U.Phase is
            when Idle .. Begin_Rest => 0,
            when Write_Rest => U.Index,
            when Compare_Rest | Begin_First => Blocks (Rest (U)),
            when Write_First => Blocks (Rest (U)) + U.Index,
            when Compare_First | Erase_Again | Restart => Blocks (Rest (U)) + Blocks (First (U))),
      Blocks => Blocks (Rest (U)) + Blocks (First (U)),
      Wait   => Wait,
      others => <>)
   with Pre => Is_Valid (U);

   --  Resets the chip so that it runs the program in its flash memory
   procedure Add_Restart (U : Upload; R : in out Step)
   with Post => R.State = R.State'Old
   is
   begin
      R.Lines (1) := (DTR => False, RTS => True,  Ms => (if U.Is_Usb then 200 else 100));
      R.Lines (2) := (DTR => False, RTS => False, Ms => 0);
      R.Count := 2;
   end Add_Restart;

   --  Until something is erased, a board in its loader still has its program. So it is started again.
   procedure Fail (U : in out Upload; Why : Failure; R : out Step)
   with Pre => Is_Valid (U), Post => Is_Valid (U) and then not Is_Running (U) and then R.State = Failed
   is
   begin
      R := New_Step (U, Failed);
      R.Why := Why;
      if U.Phase in Identify .. Describe_Flash then
         Add_Restart (U, R);
      end if;
      U.Phase := Idle;
   end Fail;

   --------------
   -- Commands --
   --------------

   type Word_List is array (Positive range <>) of Unsigned_32;

   --  Each word with its low byte first
   function Words (W : Word_List) return Bytes
   with
     Pre  => W'First = 1 and then W'Last <= 6,
     Post => Words'Result'First = 1 and then Words'Result'Last = 4 * W'Length
   is
   begin
      return R : Bytes (1 .. 4 * W'Length) do
         for I in R'Range loop
            R (I) := Byte (Shift_Right (W ((I - 1) / 4 + 1), 8 * ((I - 1) mod 4)) and 16#FF#);
         end loop;
      end return;
   end Words;

   --  A command as the ROM wants it: a header, its data, and all of that in a SLIP frame (RFC 1055).
   --  The header is 0 for a request, the command, the length of the data in 2 bytes and Check in 4, low bytes first.
   --  In the frame, C0 marks both ends; a C0 inside becomes DB DC and a DB becomes DB DD. So Packet has room for twice
   --  the length and the two ends.
   procedure Ask (U : in out Upload; Command : Commands; Data : Bytes; Wait : Positive; R : out Step; Check : Byte := 0)
   with
     Pre  => Is_Valid (U) and then Is_Running (U) and then Data'Length <= 16 + Block,
     Post => Is_Valid (U) and then U.Phase = U.Phase'Old and then R.State = Go
   is
      Plain : constant Bytes :=
        [0, Code (Command), Byte (Data'Length mod 256), Byte (Data'Length / 256)]
        & Words ([1 => Unsigned_32 (Check)]) & Data;
   begin
      R := New_Step (U, Wait => Wait);
      R.Packet (1) := 16#C0#;
      R.Length := 1;
      for I in Plain'Range loop
         pragma Loop_Invariant (R.Length in 1 .. 2 * (I - Plain'First) + 1 and then R.State = Go);
         if Plain (I) in 16#C0# | 16#DB# then
            R.Packet (R.Length + 1) := 16#DB#;
            R.Packet (R.Length + 2) := (if Plain (I) = 16#C0# then 16#DC# else 16#DD#);
            R.Length := R.Length + 2;
         else
            R.Length := R.Length + 1;
            R.Packet (R.Length) := Plain (I);
         end if;
      end loop;
      R.Length := R.Length + 1;
      R.Packet (R.Length) := 16#C0#;
      U.Waiting := Command;
      U.Left := Wait;
   end Ask;

   --  Erases the sectors for Length bytes from Offset on, and announces the blocks that Send_Block sends for them.
   --  The time to wait grows with the number of sectors.
   procedure Begin_Flash (U : in out Upload; Offset, Length : Natural; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U) and then Length in 1 .. Image_Size'Last,
     Post => Is_Valid (U) and then U.Phase = U.Phase'Old and then R.State = Go
   is
      Sectors : constant Positive := (Length + Sector - 1) / Sector;
   begin
      --  The ROM answers when it has erased; the last word says that nothing is encrypted.
      Ask (U, Flash_Begin, Words ([Unsigned_32 (Sectors * Sector), Unsigned_32 (Blocks (Length)), Block,
                                  Unsigned_32 (Offset), 0]), Wait => 5_000 + 500 * Sectors, R => R);
   end Begin_Flash;

   --  Block number Index of the part of Length bytes that begins at Offset. The last one is filled with FF, the content
   --  of erased flash memory. Sum is the exclusive or of the data and EF, as the protocol demands.
   procedure Send_Block (U : in out Upload; Offset, Length : Natural; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U) and then Offset <= U.Size and then Length <= U.Size - Offset
       and then U.Index < Blocks (Length),
     Post => Is_Valid (U) and then U.Phase = U.Phase'Old and then R.State = Go
   is
      From : constant Natural := Offset + U.Index * Block;
      Last : constant Natural := Natural'Min (Offset + Length, From + Block);
      Data : Bytes (1 .. Block) := [others => 16#FF#];
      Sum  : Byte := 16#EF#;
   begin
      Data (1 .. Last - From) := U.Program (From + 1 .. Last);
      for B of Data loop
         Sum := Sum xor B;
      end loop;
      Ask (U, Flash_Data, Words ([Block, Unsigned_32 (U.Index), 0, 0]) & Data, Wait => 5_000, Check => Sum, R => R);
   end Send_Block;

   --  Asks for the MD5 of what the flash memory holds, so that nothing has to be read back
   procedure Compare (U : in out Upload; Offset, Length : Natural; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then U.Phase = U.Phase'Old and then R.State = Go
   is
   begin
      Ask (U, Flash_MD5, Words ([Unsigned_32 (Offset), Unsigned_32 (Length), 0, 0]), Wait => 5_000, R => R);
   end Compare;

   --  The data of the command Sync, prescribed by the protocol
   Greeting : constant Bytes (1 .. 36) := [16#07#, 16#07#, 16#12#, 16#20#, others => 16#55#];

   --  Resets the chip into its loader. The first list of lines is what the USB port in the chip reacts to,
   --  the second one what the two transistors on boards with a USB-serial adapter do.
   procedure Reset_And_Greet (U : in out Upload; R : out Step)
   with Post => Is_Valid (U) and then U.Phase = Greet and then R.State = Go
   is
   begin
      U.Phase := Greet;
      U.Tries := 1;
      Ask (U, Sync, Greeting, Wait => 150, R => R);
      if U.Is_Usb then
         R.Lines := [(DTR => False, RTS => False, Ms => 100),
                     (DTR => True,  RTS => False, Ms => 100),
                     (DTR => True,  RTS => True,  Ms => 0),
                     (DTR => False, RTS => True,  Ms => 100),
                     (DTR => False, RTS => False, Ms => 100)];
         R.Count := 5;
      else
         R.Lines (1) := (DTR => False, RTS => True,  Ms => 100);
         R.Lines (2) := (DTR => True,  RTS => False, Ms => (if U.Attempt mod 2 = 1 then 50 else 550));
         R.Lines (3) := (DTR => False, RTS => False, Ms => 50);
         R.Count := 3;
      end if;
   end Reset_And_Greet;

   --  Starts the program and listens for 1.5 s to what the ROM says about it, see Listen
   procedure Begin_Restart (U : in out Upload; R : out Step)
   with Post => Is_Valid (U) and then U.Phase = Restart and then R.State = Go
   is
   begin
      U.Phase := Restart;
      U.Said := 0;
      U.Left := 1_500;
      R := New_Step (U, Wait => U.Left);
      Add_Restart (U, R);
   end Begin_Restart;

   --  What to send in the present phase
   procedure Send (U : in out Upload; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then Is_Running (U) and then R.State = Go
   is
   begin
      case Running_Phases'(U.Phase) is
         when Greet          => Ask (U, Sync, Greeting, Wait => 150, R => R);
         when Identify       => Ask (U, Security_Info, No_Bytes, Wait => 3_000, R => R);
         when Calm_Watchdogs =>
            Ask (U, Write_Reg, Words ([Watchdogs (U.Index + 1).Address, Watchdogs (U.Index + 1).Value,
                                      Watchdogs (U.Index + 1).Mask, 0]), Wait => 3_000, R => R);
         when Attach_Flash   => Ask (U, Attach, Words ([0, 0]), Wait => 3_000, R => R);
         when Describe_Flash =>
            --  4 MB, in blocks, sectors and pages of the usual size
            Ask (U, Set_Params, Words ([0, 16#40_0000#, 16#1_0000#, Sector, 256, 16#FFFF#]), Wait => 3_000, R => R);
         when Erase_First | Erase_Again => Begin_Flash (U, 0, Sector, R);
         when Begin_Rest     => Begin_Flash (U, Sector, Rest (U), R);
         when Write_Rest     => Send_Block (U, Sector, Rest (U), R);
         when Compare_Rest   => Compare (U, Sector, Rest (U), R);
         when Begin_First    => Begin_Flash (U, 0, First (U), R);
         when Write_First    => Send_Block (U, 0, First (U), R);
         when Compare_First  => Compare (U, 0, First (U), R);
         when Restart        => Begin_Restart (U, R);
      end case;
   end Send;

   --  Begins the next phase with its first command
   procedure Go_To (U : in out Upload; Next : Running_Phases; R : out Step)
   with
     Pre  => (if Next in Begin_Rest .. Compare_Rest then U.Size > Sector),
     Post => Is_Valid (U) and then Is_Running (U) and then R.State = Go
   is
   begin
      U.Phase := Next;
      U.Index := 0;
      U.Tries := 1;
      Send (U, R);
   end Go_To;

   -------------
   -- Failure --
   -------------

   --  The upload ends here. A first sector that was not found to be right is erased before that, unless the port is
   --  Gone. A board that is only silent may still take the command. However Erase_Again ends, what is told is the error
   --  that led to it.
   procedure Give_Up (U : in out Upload; Why : Failure; R : out Step; Gone : Boolean := False)
   with
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
      Before : constant Failure := U.Why;
   begin
      if U.Phase = Erase_Again then
         Fail (U, Before, R);
      elsif U.Phase in Write_First | Compare_First and then not Gone then
         U.Why := Why;
         Go_To (U, Erase_Again, R);
      else
         Fail (U, Why, R);
      end if;
   end Give_Up;

   --  No answer in time, or the port is gone
   procedure Lose (U : in out Upload; Gone : Boolean; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
   begin
      if U.Phase in Greet | Identify then
         Fail (U, (Kind => No_Answer, others => <>), R);
      else
         Give_Up (U, (Kind => Silent, Stage => Stage (U.Phase), others => <>), R, Gone);
      end if;
   end Lose;

   -------------
   -- Answers --
   -------------

   --  What the board says about itself: flags (4 bytes), use of encryption (1), purposes of its keys (7), number of the
   --  chip (4), revision (4). An answer without the last two is taken for one of an ESP32-S2, which has number 2.
   procedure Check_Chip (U : in out Upload; Info : Bytes; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U) and then Info'Last <= U.Frame'Last,
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
      Ones : Natural := 0;
   begin
      if Info'Length < 20 or else Info (Info'First + 12) /= Esp_Image.Chip then
         Fail (U, (Kind => Other_Chip, Code => (if Info'Length < 20 then 2 else Info (Info'First + 12)), others => <>),
               R);
         return;
      end if;
      for I in 0 .. 7 loop
         pragma Loop_Invariant (Ones <= I);
         Ones := Ones + Natural (Info (Info'First + 4) / 2 ** I and 1);
      end loop;

      --  Bit 0: signed programs only. Bit 2: hardly any commands. An odd number of ones: encrypted programs only.
      if (Info (Info'First) and 5) /= 0 or else Ones mod 2 = 1 then
         Fail (U, (Kind => Locked, others => <>), R);
      else
         Go_To (U, Calm_Watchdogs, R);
      end if;
   end Check_Chip;

   --  Whether Digest, 32 hexadecimal digits as the ROM sends them, is the MD5 of Part
   function Same (Digest, Part : Bytes) return Boolean
   with Pre => Digest'Last < Positive'Last and then Part'Length <= Esp_Digests.Max_Length
   is
      Right : constant String := Esp_Digests.MD5 (Part);
   begin
      return Digest'Length = Right'Length
        and then (for all I in Right'Range => Digest (Digest'First + (I - 1)) = Character'Pos (Right (I)));
   end Same;

   --  After the MD5 of a part has arrived
   procedure Go_On_If (U : in out Upload; Is_Same : Boolean; Next : Running_Phases; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U) and then Next in Begin_First | Restart,
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
   begin
      if Is_Same then
         Go_To (U, Next, R);
      else
         Give_Up (U, (Kind => Damaged, others => <>), R);
      end if;
   end Go_On_If;

   --  Data: without the status, which was good
   procedure Take_Answer (U : in out Upload; Data : Bytes; R : out Step)
   with
     Pre  => Is_Valid (U) and then U.Phase in Asking_Phases and then Data'Last <= U.Frame'Last,
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
   begin
      case Asking_Phases'(U.Phase) is
         when Greet => Go_To (U, Identify, R);
         when Identify => Check_Chip (U, Data, R);
         when Calm_Watchdogs =>
            if U.Index = Register_Writes - 1 then
               Go_To (U, Attach_Flash, R);
            else
               U.Index := U.Index + 1;
               Send (U, R);
            end if;
         when Attach_Flash => Go_To (U, Describe_Flash, R);
         when Describe_Flash => Go_To (U, Erase_First, R);
         when Erase_First => Go_To (U, (if Rest (U) > 0 then Begin_Rest else Begin_First), R);
         when Begin_Rest => Go_To (U, Write_Rest, R);
         when Begin_First => Go_To (U, Write_First, R);
         when Write_Rest | Write_First =>
            if U.Index + 1 < Blocks (if U.Phase = Write_Rest then Rest (U) else First (U)) then
               U.Index := U.Index + 1;
               U.Tries := 1;
               Send (U, R);
            else
               Go_To (U, (if U.Phase = Write_Rest then Compare_Rest else Compare_First), R);
            end if;
         when Compare_Rest => Go_On_If (U, Same (Data, U.Program (Sector + 1 .. U.Size)), Begin_First, R);
         when Compare_First => Go_On_If (U, Same (Data, U.Program (1 .. First (U))), Restart, R);
         when Erase_Again => Give_Up (U, (others => <>), R);        --  with what was said before
      end case;
   end Take_Answer;

   --  The answer has an error. Only a block is sent again, because it may have been damaged on its way.
   procedure Take_Refusal (U : in out Upload; Code : Byte; R : out Step)
   with
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then R.State /= Done and then Is_Running (U) = (R.State = Go)
   is
   begin
      if U.Phase = Identify then
         --  older chips do not know the question
         Fail (U, (Kind => Unknown_Chip, others => <>), R);
      elsif U.Phase in Write_Rest | Write_First and then U.Tries < Data_Tries then
         U.Tries := U.Tries + 1;
         Send (U, R);
      else
         Give_Up (U, (Kind => Refused, Stage => Stage (U.Phase), Code => Code), R);
      end if;
   end Take_Refusal;

   --  Whether the frame answers the last command. Others do not count: the ROM answers a greeting several times,
   --  and a program that still runs may send anything.
   --  An answer is 1, the command, the length of what follows the header in 2 bytes, a value in 4, then data and
   --  status.
   function Is_Answer (U : Upload) return Boolean is
     (U.Length >= 10 and then U.Frame (1) = 1 and then U.Frame (2) = Code (U.Waiting)
      and then Natural (U.Frame (3)) + 256 * Natural (U.Frame (4)) = U.Length - 8);

   ----------
   -- Next --
   ----------

   --  After the restart: "entry 0x" is what the ROM says when it starts the program, "waiting for download" when the
   --  chip is in its loader once more. With nothing heard, the program was written and compared, but whether it started
   --  is not known.
   procedure Listen (U : in out Upload; Received : Bytes; Elapsed : Natural; Gone : Boolean; R : out Step)
   with
     Pre  => Is_Valid (U) and then U.Phase = Restart,
     Post => Is_Valid (U) and then Is_Running (U) = (R.State = Go)
   is
      Started, Stuck : Boolean;
   begin
      for B of Received loop
         pragma Loop_Invariant (U.Phase = Restart);
         exit when U.Said = U.Heard'Last;
         U.Said := U.Said + 1;
         U.Heard (U.Said) := Character'Val (B);
      end loop;
      Started := Ada.Strings.Fixed.Index (U.Heard (1 .. U.Said), "entry 0x") > 0;
      Stuck   := Ada.Strings.Fixed.Index (U.Heard (1 .. U.Said), "waiting for download") > 0;
      if U.Left > Elapsed and then not (Gone or Started or Stuck) then
         U.Left := U.Left - Elapsed;
         R := New_Step (U, Wait => U.Left);
      else
         R := New_Step (U, Done);
         R.Started := Started;
         R.Stuck := Stuck;
         U.Phase := Idle;
      end if;
   end Listen;

   procedure Next (U : in out Upload; Received : Bytes; Elapsed : Natural; Gone : Boolean; R : out Step) is
      B : Byte;
   begin
      if U.Phase = Restart then
         Listen (U, Received, Elapsed, Gone, R);
         return;
      elsif Gone then
         Lose (U, Gone, R);
         return;
      end if;

      --  C0 stands between frames, never inside. What does not fit into a frame is not from the loader.
      for I in Received'Range loop
         pragma Loop_Invariant (Is_Valid (U) and then U.Phase in Asking_Phases);
         B := Received (I);
         if B = 16#C0# then
            if Is_Answer (U) then
               declare
                  --  The last four bytes of the frame. In a frame of 10 or 11 bytes, too short for four bytes of
                  --  status, it begins right after the header.
                  Status : constant Positive := Natural'Max (9, U.Length - 3);
                  Data   : constant Bytes := U.Frame (9 .. Status - 1);
               begin
                  U.Length := 0;
                  U.Escaped := False;

                  --  The rest of Received is dropped: the next command has not been sent, so its answer is not in
                  --  there.
                  if U.Frame (Status) /= 0 then
                     Take_Refusal (U, U.Frame (Status + 1), R);
                  else
                     Take_Answer (U, Data, R);
                  end if;
                  return;
               end;
            end if;
            U.Length := 0;
            U.Escaped := False;
         elsif B = 16#DB# then
            U.Escaped := True;
         else
            if U.Escaped then
               B := (if B = 16#DC# then 16#C0# elsif B = 16#DD# then 16#DB# else B);
               U.Escaped := False;
            end if;
            if U.Length < U.Frame'Last then
               U.Length := U.Length + 1;
               U.Frame (U.Length) := B;
            end if;
         end if;
      end loop;

      --  No answer yet. In Greet that is usual: ask again, and after Sync_Tries reset the chip again.
      if U.Left > Elapsed and then Received'Length > 0 then
         U.Left := U.Left - Elapsed;
         R := New_Step (U, Wait => U.Left);
      elsif U.Phase = Greet and then U.Tries < Sync_Tries then
         U.Tries := U.Tries + 1;
         Send (U, R);
      elsif U.Phase = Greet and then U.Attempt < Attempts then
         U.Attempt := U.Attempt + 1;
         Reset_And_Greet (U, R);
      else
         Lose (U, Gone, R);
      end if;
   end Next;

   -----------
   -- Start --
   -----------

   procedure Start (U : in out Upload; Image : Bytes; Usb : Boolean; R : out Step) is
   begin
      U.Program := Image;
      U.Is_Usb := Usb;
      U.Attempt := 1;
      U.Length := 0;
      U.Escaped := False;
      U.Index := 0;
      Reset_And_Greet (U, R);
   end Start;

end Esp_Loader;
