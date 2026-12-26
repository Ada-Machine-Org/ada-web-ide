--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Bridge; use Bridge;
with Devices.Sessions;
with Interfaces; use Interfaces;

package body Devices.Picoboot is

   Magic       : constant Unsigned_32 := 16#431F_D10B#;             --  begins each command
   Flash       : constant Unsigned_32 := 16#1000_0000#;             --  where the flash memory begins
   RAM_End     : constant Unsigned_32 := 16#2004_2000#;             --  the stack pointer that a restart asks for
   Sector_Size : constant := 4096;                                  --  what is erased at once
   Page_Size   : constant := 256;                                   --  the unit of writing; a command may write several

   --  The top bit of a command means that data comes in
   type Commands is (Exclusive, Reboot, Erase, Write, Exit_XIP, Read);
   Code : constant array (Commands) of Byte := [1, 2, 3, 5, 6, 16#84#];

   --  What an upload does, one after the other. The flash memory cannot be erased or written while programs may be run
   --  from it (XIP, execute in place), so that is left first. The phases that are Counted make the progress: each
   --  sector is erased, written and compared once.
   type Phases is (Connect, Leave_XIP, Erase_All, Write_Rest, Compare_Rest, Write_First, Compare_First, Restart);
   subtype Counted is Phases range Erase_All .. Compare_First;

   --  Where a command is, that is, which transfer was asked for last:
   --     Preparing       reset or reclaim, before the first command and before the ones of Undo
   --     Sending         the 32 bytes of the command
   --     Writing         its data, to the Pico
   --     Reading         its data, from the Pico
   --     Acknowledging   the transfer that ends it
   --     Asking_Why      the status, after the Pico refused one of the others
   type Stages is (Preparing, Sending, Writing, Reading, Acknowledging, Asking_Why);

   type Session is limited record
      Image     : Bytes_Access;                 --  whole pages
      Length    : Natural := 0;                 --  of the image as it was given
      Room      : Natural := 0;
      Sectors   : Natural := 0;
      Phase     : Phases := Connect;
      Sector    : Natural := 0;                 --  from 0 on
      Command   : Commands := Exclusive;
      Stage     : Stages := Preparing;
      Second    : Boolean := False;             --  claimed for the second time
      Token     : Unsigned_32 := 1;             --  number of the next command
      Done      : Natural := 0;                 --  sectors of all phases
      Differs   : Boolean := False;             --  what was read is not what was written
      Undo      : Boolean := False;             --  erasing a first sector that may be damaged; Title and Text say why
      Title     : Unbounded_String;
      Text      : Unbounded_String;
   end record;
   type Session_Access is access Session;

   package All_Sessions is new Devices.Sessions (Session, Session_Access);

   function Start (Image : Bytes; Room : Natural) return Positive is
      S : constant Session_Access := new Session;
      Size : constant Natural := (Image'Length + Page_Size - 1) / Page_Size * Page_Size;
   begin
      S.Length := Image'Length;
      S.Room := Room;
      S.Sectors := (Size + Sector_Size - 1) / Sector_Size;
      S.Image := new Bytes (1 .. Size);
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

   function Failed (Title, Message : String) return JSON.Value is
      E : constant JSON.Value := JSON.New_Object;
   begin
      E.Set ("title", Title);
      E.Set ("message", Message);
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("do", "error");
         R.Set ("error", E);
      end return;
   end Failed;

   function Transfer (Kind : String) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("do", Kind);
      end return;
   end Transfer;

   function Fetch (Length : Positive) return JSON.Value is
   begin
      return R : constant JSON.Value := Transfer ("in") do
         R.Set ("length", Length);
      end return;
   end Fetch;

   function Step_Name (Phase : Phases) return String is
     (case Phase is
         when Connect | Leave_XIP          => "Connect",
         when Erase_All                    => "Erase",
         when Write_Rest | Write_First     => "Write",
         when Compare_Rest | Compare_First => "Compare",
         when Restart                      => "Start");

   --  The part of the image that belongs to the sector
   function Part (S : Session) return Bytes is
     (S.Image (S.Sector * Sector_Size + 1 .. Natural'Min (S.Image'Last, (S.Sector + 1) * Sector_Size)));

   --  V with its low byte first. At_Byte counts from 0, like the offsets in picoboot.h.
   procedure Put (B : in out Bytes; At_Byte : Natural; V : Unsigned_32) is
   begin
      for I in 0 .. 3 loop
         B (At_Byte + I + 1) := Byte (Shift_Right (V, 8 * I) and 16#FF#);
      end loop;
   end Put;

   --  The 32 bytes with which a command begins (struct picoboot_cmd), by their offsets:
   --     0 magic, 4 token, 8 command, 9 length of its arguments, 12 length of the data that follows, 16 the arguments.
   --  B counts from 1, so B (9) is the command. The arguments: 1 to shut out the USB drive (Exclusive); address and
   --  size (Erase, Write, Read); program counter, stack pointer and delay in ms (Reboot). There a program counter of 0
   --  means the usual start from the flash memory.
   function Send (S : in out Session; Command : Commands) return JSON.Value is
      B : Bytes (1 .. 32) := [others => 0];
      At_Flash : constant Unsigned_32 := Flash + Unsigned_32 (S.Sector * Sector_Size);
      Length : Natural := 0;                    --  of the data that goes along
   begin
      case Command is
         when Exclusive => B (17) := 1; B (10) := 1;
         when Exit_XIP  => null;
         when Erase     => Put (B, 16, At_Flash); Put (B, 20, Sector_Size); B (10) := 8;
         when Reboot    => Put (B, 20, RAM_End); Put (B, 24, 500); B (10) := 12;
         when Read | Write =>
            Length := Part (S)'Length;
            Put (B, 16, At_Flash); Put (B, 20, Unsigned_32 (Length)); B (10) := 8;
      end case;
      Put (B, 0, Magic);
      Put (B, 4, S.Token);
      Put (B, 12, Unsigned_32 (Length));
      B (9) := Code (Command);
      S.Token := S.Token + 1;
      S.Command := Command;
      S.Stage := Sending;
      Answer (B);
      return Transfer ("out");
   end Send;

   --  Sends the command of the present phase for the present sector, and says how far the upload is
   function Begin_Phase (S : in out Session) return JSON.Value is
      R : constant JSON.Value :=
        Send (S, (case S.Phase is
                     when Connect                      => Exclusive,
                     when Leave_XIP                    => Exit_XIP,
                     when Erase_All                    => Erase,
                     when Write_Rest | Write_First     => Write,
                     when Compare_Rest | Compare_First => Read,
                     when Restart                      => Reboot));
      use type JSON.Number;
   begin
      if S.Phase in Counted then
         R.Set ("step", Step_Name (S.Phase));
         R.Set ("at", JSON.To_Value (JSON.Number (S.Done) / JSON.Number (3 * S.Sectors)));
         S.Done := S.Done + 1;
      elsif S.Phase = Restart then
         R.Set ("step", Step_Name (S.Phase));
         R.Set ("at", 1);
      end if;
      return R;
   end Begin_Phase;

   --  A command has ended well: on to the next sector or, after the last one, to the next phase. The phases for the
   --  rest begin at sector 1. With one sector there is no rest: Erase_All, Write_First, Compare_First. An empty image
   --  only restarts the Pico.
   function Go_On (S : in out Session) return JSON.Value is
   begin
      if S.Phase = Restart then
         return Transfer ("done");
      elsif S.Phase in Erase_All .. Compare_Rest and then S.Sector + 1 < S.Sectors then
         S.Sector := S.Sector + 1;
      else
         S.Phase := Phases'Succ (S.Phase);
         S.Sector := 0;
         if S.Phase = Write_Rest and then S.Sectors = 1 then
            S.Phase := Write_First;
         elsif S.Phase in Write_Rest | Compare_Rest then
            S.Sector := 1;
         elsif S.Phase = Erase_All and then S.Sectors = 0 then
            S.Phase := Restart;
         end if;
      end if;
      return Begin_Phase (S);
   end Go_On;

   --  The upload ends here. A first sector that was not found to be right is erased before that; the error is told
   --  whether or not that succeeds.
   --  Stuck: a command did not end, so the Pico takes no other one until its interface is reset.
   function Give_Up (S : in out Session; Title, Message : String; Stuck : Boolean) return JSON.Value is
   begin
      if S.Phase in Write_First | Compare_First then
         S.Undo := True;
         S.Title := To_Unbounded_String (Title);
         S.Text := To_Unbounded_String (Message);
         if Stuck then
            S.Stage := Preparing;
            return R : constant JSON.Value := Transfer ("reclaim") do
               R.Set ("undo", True);            --  if it fails, that is not what to say
            end return;
         end if;
         return Send (S, Erase);
      end if;
      return Failed (Title, Message);
   end Give_Up;

   --  Why a transfer did not succeed: the Pico refused it, did not react in time, or the browser reported an error
   type Reasons is (Refused, Silent, Gone);

   --  What follows from a transfer that did not succeed. Why completes "At step ...:".
   function Trouble (S : in out Session; Reason : Reasons; Why : String) return JSON.Value is
      Last : constant Natural := (if Why'Length > 0 and then Why (Why'Last) = '.' then Why'Last - 1 else Why'Last);
   begin
      if S.Undo then
         return Failed (To_String (S.Title), To_String (S.Text));
      elsif S.Phase = Connect and then not S.Second and then Reason /= Gone then
         --  An earlier upload may have left transfers that still wait. Closing the device drops them.
         S.Second := True;
         S.Stage := Preparing;
         return Transfer ("reclaim");
      elsif S.Phase = Restart then
         --  The board leaves the bus when it restarts, perhaps before its answer is through.
         return (if Reason = Gone then Transfer ("done")
                 else Failed ("Written, but not started", "The program is on the Pico, but it did not restart. "
                              & "Unplug it and plug it in again without BOOTSEL."));
      end if;
      return Give_Up (S, "The upload stopped", "At """ & Step_Name (S.Phase) & """: " & Why (Why'First .. Last)
                      & ". Hold BOOTSEL and plug in the Pico again.", Stuck => Reason /= Gone);
   end Trouble;

   --  Data is struct picoboot_cmd_status: the token, then the number of the error (enum picoboot_status) as 32 bits
   function Status_Text (Data : Bytes) return String is
      Number : constant Natural := (if Data'Length >= 8 and then Data (Data'First + 5 .. Data'First + 7) = [0, 0, 0]
                                    then Natural (Data (Data'First + 4)) else 0);
   begin
      return (case Number is
                 when 1 => "unknown command",
                 when 2 => "wrong command length",
                 when 3 => "wrong transfer length",
                 when 4 => "address outside the memory",
                 when 5 => "address not aligned",
                 when 6 => "another program wrote at the same time",
                 when 7 => "the board is restarting",
                 when 8 => "unknown error",
                 when others => "the Pico refused");
   end Status_Text;

   --  Each command ends with an acknowledgement against the direction of its data
   function Acknowledge (S : in out Session) return JSON.Value is
   begin
      S.Stage := Acknowledging;
      if S.Command = Read then
         Answer ([0]);                          --  like picotool, one byte instead of an empty packet
         return Transfer ("out");
      end if;
      return Fetch (64);
   end Acknowledge;

   --  The transfer that was asked for has ended well. Data is what came in.
   function Transferred (S : in out Session; Data : Bytes) return JSON.Value is
   begin
      case S.Stage is
         when Preparing =>
            return Send (S, Exclusive);
         when Sending =>
            if S.Command = Read then
               S.Stage := Reading;
               return Fetch (Part (S)'Length);
            elsif S.Command = Write then
               S.Stage := Writing;
               Answer (Part (S));
               return Transfer ("out");
            end if;
            return Acknowledge (S);
         when Writing =>
            return Acknowledge (S);
         when Reading =>
            if Data'Length /= Part (S)'Length then
               return Trouble (S, Refused, "the Pico sent too little");
            end if;
            S.Differs := Data /= Part (S);      --  looked at after the acknowledgement
            return Acknowledge (S);
         when Acknowledging =>
            if S.Command = Read and then S.Differs then
               S.Differs := False;
               return Give_Up (S, "The program did not arrive intact", "What the Pico holds differs from what was sent, "
                               & "so it was not started. Try again. If it stays like this, its flash memory may be worn out or too small.",
                               Stuck => False);
            elsif S.Undo then
               --  after a reset, what comes before an erase in every upload
               return (case S.Command is
                          when Exclusive => Send (S, Exit_XIP),
                          when Exit_XIP  => Send (S, Erase),
                          when others    => Failed (To_String (S.Title), To_String (S.Text)));
            end if;
            return Go_On (S);
         when Asking_Why =>
            raise Program_Error;
      end case;
   end Transferred;

   function Next (Id : Natural; Event, Message : String; Data : Bytes) return JSON.Value is
      S : Session renames All_Sessions.Get (Id).all;
   begin
      if Event = "start" then
         if S.Length > S.Room then
            return Failed ("The program is too large", "It has" & S.Length'Image & " bytes, the flash memory" & S.Room'Image & ".");
         end if;
         return R : constant JSON.Value := Transfer ("reset") do
            R.Set ("step", Step_Name (Connect));
            R.Set ("at", 0);
         end return;
      elsif S.Stage = Asking_Why then
         return Trouble (S, Refused, Status_Text (if Event = "ok" then Data else No_Bytes));
      elsif Event = "ok" then
         return Transferred (S, Data);
      elsif Event = "stall" then
         S.Stage := Asking_Why;
         return Transfer ("status");
      elsif Event = "silent" then
         return Trouble (S, Silent, "the Pico does not answer");
      else
         return Trouble (S, Gone, Message);
      end if;
   end Next;

end Devices.Picoboot;
