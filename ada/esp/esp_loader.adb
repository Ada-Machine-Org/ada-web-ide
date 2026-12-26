--  SPDX-License-Identifier: AGPL-3.0-or-later
with Interfaces; use Interfaces;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Esp_Digests;
with Esp_Image;

package body Esp_Loader is

   Sector     : constant := 4096;
   Block      : constant := 1024;                          --  what the ROM takes at once
   Room       : constant := 1024 * 1024;                   --  far more than fits into the RAM
   Data_Tries : constant := 3;
   Sync_Tries : constant := 6;
   Attempts   : constant := 4;                             --  to reset the chip into its loader

   type Commands is (Flash_Begin, Flash_Data, Sync, Write_Reg, Set_Params, Attach, Flash_MD5, Security_Info);
   for Commands use (Flash_Begin => 16#02#, Flash_Data => 16#03#, Sync => 16#08#, Write_Reg => 16#09#,
                     Set_Params => 16#0B#, Attach => 16#0D#, Flash_MD5 => 16#13#, Security_Info => 16#14#);

   --  What an upload does, one after the other. Begin_Rest, Write_Rest and Compare_Rest are left out if the image fits
   --  into the first sector. In each phase one command waits for its answer; in Restart only text is expected.
   --  Erase_Again is only entered by Give_Up.
   type Phases is
     (Idle, Greet, Identify, Calm_Watchdogs, Attach_Flash, Describe_Flash,
      Erase_First, Begin_Rest, Write_Rest, Compare_Rest, Begin_First, Write_First, Compare_First,
      Erase_Again,                                         --  after a failure, a first sector that may be damaged
      Restart);

   type Register_Write is record
      Address, Value, Mask : Unsigned_32;
   end record;

   --  On the chip's own USB port, the watchdogs of the program that ran before keep running in the loader.
   Watchdogs : constant array (1 .. 6) of Register_Write :=
     [(16#6000_80A8#, 16#50D8_3AA1#, 16#FFFF_FFFF#),       --  lift the write protection of the RTC watchdog
      (16#6000_8090#, 0,             16#FFFF_FFFF#),       --  stop it
      (16#6000_80A8#, 0,             16#FFFF_FFFF#),

      --  The same for the super watchdog, which can only be told to feed itself
      (16#6000_80B0#, 16#8F1D_312A#, 16#FFFF_FFFF#),
      (16#6000_80AC#, 16#8000_0000#, 16#8000_0000#),
      (16#6000_80B0#, 0,             16#FFFF_FFFF#)];

   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

   --  The state of the one upload. Program is null only before the first Start.
   Phase   : Phases := Idle;
   Is_Usb  : Boolean := False;
   Program : Bytes_Access;
   Attempt : Positive := 1;                                --  resets so far
   Tries   : Natural := 0;                                 --  of the command that waits for its answer
   Index   : Natural := 0;                                 --  block or register write in the present phase
   Waiting : Commands := Sync;
   Left    : Integer := 0;                                 --  milliseconds until the answer is late
   Frame   : constant Bytes_Access := new Bytes'(1 .. 4096 => 0);         --  without its escapes
   Length  : Natural := 0;                                 --  of what has arrived of a frame
   Escaped : Boolean := False;                             --  the last byte was DB, which changes the next one
   Heard   : String (1 .. 4096) := [others => ' '];        --  what the ROM says after the restart
   Said    : Natural := 0;
   Title   : Unbounded_String;                             --  what to say after Erase_Again
   Text    : Unbounded_String;

   function Size return Natural is (Program.all'Length);

   --  The image is written in two parts: the first sector (First bytes) and what follows it (Rest bytes)
   function Rest return Natural is (Integer'Max (0, Size - Sector));
   function First return Natural is (Natural'Min (Size, Sector));

   ------------
   -- Steps --
   ------------

   function Name return String is
     (case Phase is
         when Idle | Greet | Identify | Calm_Watchdogs | Attach_Flash | Describe_Flash => "Connect",
         when Erase_First | Begin_Rest | Begin_First | Erase_Again => "Erase",
         when Write_Rest | Write_First => "Write",
         when Compare_Rest | Compare_First => "Compare",
         when Restart => "Start");

   --  How many blocks Length bytes take
   function Blocks (Length : Natural) return Natural is ((Length + Block - 1) / Block);

   --  By blocks written; erasing and comparing count nothing. The first 5 % are for connecting, the last 5 % for the
   --  restart.
   function Progress return JSON.Number is
      Done : constant Natural :=
        (case Phase is
            when Idle .. Begin_Rest => 0,
            when Write_Rest => Index,
            when Compare_Rest | Begin_First => Blocks (Rest),
            when Write_First => Blocks (Rest) + Index,
            when Compare_First | Erase_Again | Restart => Blocks (Rest) + Blocks (First));
      use type JSON.Number;
   begin
      return (if Phase = Restart then 1.0
              else 0.05 + 0.9 * JSON.Number (Done) / JSON.Number (Blocks (Rest) + Blocks (First)));
   end Progress;

   --  A step without lines and bytes; see Esp for its members
   function Step (State : String := "go"; Wait : Natural := 0) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("state", State);
         R.Set ("step", Name);
         R.Set ("at", JSON.To_Value (Progress));
         R.Set ("wait", Wait);
      end return;
   end Step;

   --  Adds one setting of the lines to a step
   procedure Lines (To : JSON.Value; DTR, RTS : Boolean; Ms : Natural) is
      Line : constant JSON.Value := JSON.New_Object;
   begin
      if not To.Has ("lines") then
         To.Set ("lines", JSON.New_Array);
      end if;
      Line.Set ("dtr", DTR);
      Line.Set ("rts", RTS);
      Line.Set ("ms", Ms);
      To.Get ("lines").Append (Line);
   end Lines;

   --  Resets the chip so that it runs the program in its flash memory
   procedure Add_Restart (To : JSON.Value) is
   begin
      Lines (To, DTR => False, RTS => True,  Ms => (if Is_Usb then 200 else 100));
      Lines (To, DTR => False, RTS => False, Ms => 0);
   end Add_Restart;

   --  Until something is erased, a board in its loader still has its program. So it is started again.
   function Failure (Title, Text : String) return JSON.Value is
      Restarts : constant Boolean := Phase in Identify .. Describe_Flash;
   begin
      return R : constant JSON.Value := Step ("failed") do
         R.Set ("title", Title);
         R.Set ("text", Text & (if Restarts then " Press RESET if the program on the board does not run." else ""));
         if Restarts then
            Add_Restart (R);
         end if;
         Phase := Idle;
      end return;
   end Failure;

   function Go_To (Next : Phases) return JSON.Value;

   --  The upload ends here. A first sector that was not found to be right is erased before that, unless the port is
   --  Gone. A board that is only silent may still take the command. However Erase_Again ends, what is told is the error
   --  that led to it.
   function Give_Up (Title, Text : String; Gone : Boolean := False) return JSON.Value is
   begin
      if Phase = Erase_Again then
         return Failure (To_String (Esp_Loader.Title), To_String (Esp_Loader.Text));
      elsif Phase in Write_First | Compare_First and then not Gone then
         Esp_Loader.Title := To_Unbounded_String (Title);
         Esp_Loader.Text := To_Unbounded_String (Text);
         return Go_To (Erase_Again);
      end if;
      return Failure (Title, Text);
   end Give_Up;

   --  A board that will never take the program, so that the page can ask for another one
   function Unfit (Title, Text : String) return JSON.Value is
   begin
      return R : constant JSON.Value := Failure (Title, Text & " Nothing was written.") do
         R.Set ("unfit", True);
      end return;
   end Unfit;

   By_Hand : constant String :=
     "Hold BOOT, press and let go of RESET, then let go of BOOT, and try again.";

   --  No answer in time, or the port is gone
   function Lost (Gone : Boolean) return JSON.Value is
     (if Phase in Greet | Identify
      then Failure ("The ESP32-C3 does not answer",
                    By_Hand & " If that does not help, look for another program or browser tab that uses the port, "
                    & "and for a USB cable without data lines.")
      else Give_Up ("The upload stopped", "At """ & Name & """: the board does not answer any more. " & By_Hand, Gone));

   --------------
   -- Commands --
   --------------

   type Word_List is array (Positive range <>) of Unsigned_32;

   --  Each word with its low byte first
   function Words (W : Word_List) return Bytes is
   begin
      return R : Bytes (1 .. 4 * W'Length) do
         for I in R'Range loop
            R (I) := Byte (Shift_Right (W (W'First + (I - 1) / 4), 8 * ((I - 1) mod 4)) and 16#FF#);
         end loop;
      end return;
   end Words;

   --  A command as the ROM wants it: a header, its data, and all of that in a SLIP frame (RFC 1055).
   --  The header is 0 for a request, the command, the length of the data in 2 bytes and Check in 4, low bytes first.
   --  In the frame, C0 marks both ends; a C0 inside becomes DB DC and a DB becomes DB DD. So Packet has room for twice
   --  the length and the two ends.
   function Ask (Command : Commands; Data : Bytes; Wait : Positive; Check : Byte := 0) return JSON.Value is
      Plain  : constant Bytes :=
        [0, Commands'Enum_Rep (Command), Byte (Data'Length mod 256), Byte (Data'Length / 256)]
        & Words ([1 => Unsigned_32 (Check)]) & Data;
      Packet : Bytes (1 .. 2 * Plain'Length + 2);
      Last   : Natural := 1;
   begin
      Packet (1) := 16#C0#;
      for B of Plain loop
         if B in 16#C0# | 16#DB# then
            Packet (Last + 1) := 16#DB#;
            Packet (Last + 2) := (if B = 16#C0# then 16#DC# else 16#DD#);
            Last := Last + 2;
         else
            Last := Last + 1;
            Packet (Last) := B;
         end if;
      end loop;
      Last := Last + 1;
      Packet (Last) := 16#C0#;
      Answer (Packet (1 .. Last));
      Waiting := Command;
      Left := Wait;
      return Step (Wait => Wait);
   end Ask;

   --  Erases the sectors for Length bytes from Offset on, and announces the blocks that Send_Block sends for them.
   --  The time to wait grows with the number of sectors. Length > 0.
   function Begin_Flash (Offset, Length : Natural) return JSON.Value is
      Sectors : constant Positive := (Length + Sector - 1) / Sector;
   begin
      --  The ROM answers when it has erased; the last word says that nothing is encrypted.
      return Ask (Flash_Begin, Words ([Unsigned_32 (Sectors * Sector), Unsigned_32 (Blocks (Length)), Block,
                                          Unsigned_32 (Offset), 0]), Wait => 5_000 + 500 * Sectors);
   end Begin_Flash;

   --  Block number Index of the part of Length bytes that begins at Offset. The last one is filled with FF, the content
   --  of erased flash memory. Sum is the exclusive or of the data and EF, as the protocol demands.
   function Send_Block (Offset, Length : Natural) return JSON.Value is
      From : constant Natural := Offset + Index * Block;
      Last : constant Natural := Natural'Min (Offset + Length, From + Block);
      Data : Bytes (1 .. Block) := [others => 16#FF#];
      Sum  : Byte := 16#EF#;
   begin
      Data (1 .. Last - From) := Program (Program'First + From .. Program'First + Last - 1);
      for B of Data loop
         Sum := Sum xor B;
      end loop;
      return Ask (Flash_Data, Words ([Block, Unsigned_32 (Index), 0, 0]) & Data, Wait => 5_000, Check => Sum);
   end Send_Block;

   --  Asks for the MD5 of what the flash memory holds, so that nothing has to be read back
   function Compare (Offset, Length : Natural) return JSON.Value is
     (Ask (Flash_MD5, Words ([Unsigned_32 (Offset), Unsigned_32 (Length), 0, 0]), Wait => 5_000));

   --  The data of the command Sync, prescribed by the protocol
   Greeting : constant Bytes := [16#07#, 16#07#, 16#12#, 16#20#] & [1 .. 32 => 16#55#];

   --  Resets the chip into its loader. The first pair of lines is what the USB port in the chip reacts to,
   --  the second one what the two transistors on boards with a USB-serial adapter do.
   function Reset_And_Greet return JSON.Value is
      R : constant JSON.Value := Ask (Sync, Greeting, Wait => 150);
   begin
      if Is_Usb then
         Lines (R, DTR => False, RTS => False, Ms => 100);
         Lines (R, DTR => True,  RTS => False, Ms => 100);
         Lines (R, DTR => True,  RTS => True,  Ms => 0);
         Lines (R, DTR => False, RTS => True,  Ms => 100);
         Lines (R, DTR => False, RTS => False, Ms => 100);
      else
         Lines (R, DTR => False, RTS => True,  Ms => 100);
         Lines (R, DTR => True,  RTS => False, Ms => (if Attempt mod 2 = 1 then 50 else 550));
         Lines (R, DTR => False, RTS => False, Ms => 50);
      end if;
      Phase := Greet;
      Tries := 1;
      return R;
   end Reset_And_Greet;

   --  Starts the program and listens for 1.5 s to what the ROM says about it, see Listen
   function Begin_Restart return JSON.Value is
   begin
      Phase := Restart;
      Said := 0;
      Left := 1_500;
      return R : constant JSON.Value := Step (Wait => Left) do
         Add_Restart (R);
      end return;
   end Begin_Restart;

   --  What to send in the present phase
   function Send return JSON.Value is
     (case Phase is
         when Greet          => Ask (Sync, Greeting, Wait => 150),
         when Identify       => Ask (Security_Info, No_Bytes, Wait => 3_000),
         when Calm_Watchdogs =>
           Ask (Write_Reg, Words ([Watchdogs (Index + 1).Address, Watchdogs (Index + 1).Value,
                                      Watchdogs (Index + 1).Mask, 0]), Wait => 3_000),
         when Attach_Flash   => Ask (Attach, Words ([0, 0]), Wait => 3_000),
         when Describe_Flash =>                            --  4 MB, in blocks, sectors and pages of the usual size
           Ask (Set_Params, Words ([0, 16#40_0000#, 16#1_0000#, Sector, 256, 16#FFFF#]), Wait => 3_000),
         when Erase_First | Erase_Again => Begin_Flash (0, Sector),
         when Begin_Rest     => Begin_Flash (Sector, Rest),
         when Write_Rest     => Send_Block (Sector, Rest),
         when Compare_Rest   => Compare (Sector, Rest),
         when Begin_First    => Begin_Flash (0, First),
         when Write_First    => Send_Block (0, First),
         when Compare_First  => Compare (0, First),
         when Restart        => Begin_Restart,
         when Idle           => raise Program_Error with "no upload is running");

   -------------
   -- Answers --
   -------------

   --  Begins the next phase with its first command
   function Go_To (Next : Phases) return JSON.Value is
   begin
      Phase := Next;
      Index := 0;
      Tries := 1;
      return Send;
   end Go_To;

   function Reason (Code : Byte) return String is
     (case Code is
         when 5      => "the board did not understand a message",
         when 6      => "the board could not do what it was told",
         when 7      => "data arrived damaged",
         when 8      => "the flash memory could not be written",
         when 9      => "the flash memory could not be read",
         when others => "the board reports error" & Code'Image);

   --  What the board says about itself: flags (4 bytes), use of encryption (1), purposes of its keys (7), number of the
   --  chip (4), revision (4). An answer without the last two is taken for one of an ESP32-S2.
   function Identified (Info : Bytes) return JSON.Value is
      Ones : Natural := 0;
   begin
      if Info'Length < 20 or else Info (Info'First + 12) /= Esp_Image.Chip then
         declare
            Number : constant Natural := (if Info'Length < 20 then 2 else Natural (Info (Info'First + 12)));
         begin
            return Unfit ("This is not an ESP32-C3",
                          "The board reports " & (case Number is
                                                     when 2      => "an ESP32-S2",
                                                     when 9      => "an ESP32-S3",
                                                     when 12     => "an ESP32-C2",
                                                     when 13     => "an ESP32-C6",
                                                     when 16     => "an ESP32-H2",
                                                     when others => "another chip (number" & Number'Image & ")")
                          & ".");
         end;
      end if;
      for I in 0 .. 7 loop
         Ones := Ones + Natural (Info (Info'First + 4) / 2 ** I and 1);
      end loop;

      --  Bit 0: signed programs only. Bit 2: hardly any commands. An odd number of ones: encrypted programs only.
      if (Info (Info'First) and 5) /= 0 or else Ones mod 2 = 1 then
         return Unfit ("This board is locked", "Its fuses are set so that it takes only signed or encrypted programs.");
      end if;
      return Go_To (Calm_Watchdogs);
   end Identified;

   --  Whether Digest, 32 hexadecimal digits as the ROM sends them, is the MD5 of this part of the image
   function Same (Digest : Bytes; Offset, Length : Natural) return Boolean is
     (Bridge.To_String (Digest)
        = Esp_Digests.MD5 (Program (Program'First + Offset .. Program'First + Offset + Length - 1)));

   function Damaged return JSON.Value is
     (Give_Up ("The program did not arrive intact",
               "What the board holds differs from what was sent. Try again. If it stays like this, try another cable; "
               & "the flash memory may also be worn out."));

   --  Data: without the status, which was good
   function Answered (Data : Bytes) return JSON.Value is
   begin
      case Phase is
         when Greet => return Go_To (Identify);
         when Identify => return Identified (Data);
         when Calm_Watchdogs =>
            Index := Index + 1;
            return (if Index = Watchdogs'Length then Go_To (Attach_Flash) else Send);
         when Attach_Flash => return Go_To (Describe_Flash);
         when Describe_Flash => return Go_To (Erase_First);
         when Erase_First => return Go_To (if Rest > 0 then Begin_Rest else Begin_First);
         when Begin_Rest => return Go_To (Write_Rest);
         when Begin_First => return Go_To (Write_First);
         when Write_Rest | Write_First =>
            Index := Index + 1;
            Tries := 1;
            if Index < Blocks (if Phase = Write_Rest then Rest else First) then
               return Send;
            end if;
            return Go_To (if Phase = Write_Rest then Compare_Rest else Compare_First);
         when Compare_Rest =>
            return (if Same (Data, Sector, Rest) then Go_To (Begin_First) else Damaged);
         when Compare_First =>
            return (if Same (Data, 0, First) then Go_To (Restart) else Damaged);
         when Erase_Again => return Give_Up ("", "");      --  with what was said before
         when Idle | Restart =>
            raise Program_Error with "unexpected answer";
      end case;
   end Answered;

   --  The answer has an error. Only a block is sent again, because it may have been damaged on its way.
   function Refused (Code : Byte) return JSON.Value is
   begin
      if Phase = Identify then                             --  older chips do not know the question
         return Unfit ("This is not an ESP32-C3", "The board does not say which chip it has.");
      elsif Phase in Write_Rest | Write_First and then Tries < Data_Tries then
         Tries := Tries + 1;
         return Send;
      end if;
      return Give_Up ("The upload stopped", "At """ & Name & """: " & Reason (Code) & ". Try again. " & By_Hand);
   end Refused;

   --  Whether the frame answers the last command. Others do not count: the ROM answers a greeting several times,
   --  and a program that still runs may send anything.
   --  An answer is 1, the command, the length of what follows the header in 2 bytes, a value in 4, then data and
   --  status.
   function Is_Answer return Boolean is
     (Length >= 10 and then Frame (1) = 1 and then Frame (2) = Commands'Enum_Rep (Waiting)
      and then Natural (Frame (3)) + 256 * Natural (Frame (4)) = Length - 8);

   ----------
   -- Next --
   ----------

   function Next (Received : Bytes; Elapsed : Natural; Gone : Boolean) return JSON.Value is

      --  After the restart: "entry 0x" is what the ROM says when it starts the program, "waiting for download" when the
      --  chip is in its loader once more.
      function Listen return JSON.Value is
         Started, Stuck : Boolean;
      begin
         for B of Received loop
            exit when Said = Heard'Last;
            Said := Said + 1;
            Heard (Said) := Character'Val (B);
         end loop;
         Started := Ada.Strings.Fixed.Index (Heard (1 .. Said), "entry 0x") > 0;
         Stuck   := Ada.Strings.Fixed.Index (Heard (1 .. Said), "waiting for download") > 0;
         Left    := Left - Elapsed;
         if Left > 0 and then not (Gone or Started or Stuck) then
            return Step (Wait => Left);
         end if;
         return R : constant JSON.Value := Step ("done") do
            --  With nothing heard, the program was written and compared, but whether it started is not known.
            R.Set ("started", Started);
            if not Started then
               R.Set ("text", (if Stuck then "The board is still in its loader. " else "")
                      & "Press RESET on the board if the program does not run.");
            end if;
            Phase := Idle;
         end return;
      end Listen;

   begin
      if Phase = Idle then
         raise Program_Error with "no upload is running";
      elsif Phase = Restart then
         return Listen;
      elsif Gone then
         return Lost (Gone);
      end if;

      --  C0 stands between frames, never inside. What does not fit into a frame is not from the loader.
      for I in Received'Range loop
         declare
            B : Byte := Received (I);
         begin
            if B = 16#C0# then
               if Is_Answer then
                  declare
                     --  The last four bytes of the frame. In a frame of 10 or 11 bytes, too short for four bytes of
                     --  status, it begins right after the header.
                     Status : constant Positive := Natural'Max (9, Length - 3);
                     Data   : constant Bytes := Frame (9 .. Status - 1);
                     Bad    : constant Boolean := Frame (Status) /= 0;
                     Code   : constant Byte := Frame (Status + 1);
                  begin
                     Length := 0;
                     Escaped := False;

                     --  The rest of Received is dropped: the next command has not been sent, so its answer is not in
                     --  there.
                     return (if Bad then Refused (Code) else Answered (Data));
                  end;
               end if;
               Length := 0;
               Escaped := False;
            elsif B = 16#DB# then
               Escaped := True;
            else
               if Escaped then
                  B := (if B = 16#DC# then 16#C0# elsif B = 16#DD# then 16#DB# else B);
                  Escaped := False;
               end if;
               if Length < Frame'Last then
                  Length := Length + 1;
                  Frame (Length) := B;
               end if;
            end if;
         end;
      end loop;

      --  No answer yet. In Greet that is usual: ask again, and after Sync_Tries reset the chip again.
      Left := Left - Elapsed;
      if Left > 0 and then Received'Length > 0 then
         return Step (Wait => Left);
      elsif Phase = Greet and then Tries < Sync_Tries then
         Tries := Tries + 1;
         return Send;
      elsif Phase = Greet and then Attempt < Attempts then
         Attempt := Attempt + 1;
         return Reset_And_Greet;
      end if;
      return Lost (Gone);
   end Next;

   -----------
   -- Start --
   -----------

   function Start (Image : Bytes; Usb : Boolean) return JSON.Value is
   begin
      if Image'Length < 64 or else Image (Image'First) /= Esp_Image.Magic then
         raise Constraint_Error with "this is not an image for the ESP32-C3";
      elsif Image'Length > Room then
         raise Constraint_Error with "the image is too large";
      end if;
      Free (Program);
      Program := new Bytes'(Image);
      Is_Usb := Usb;
      Attempt := 1;
      Length := 0;
      Escaped := False;
      Index := 0;
      return Reset_And_Greet;
   end Start;

end Esp_Loader;
