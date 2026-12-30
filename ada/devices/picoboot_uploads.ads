--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces;
with Octets; use Octets;

--  Upload to the Pico: PICOBOOT, the vendor interface of the RP2040's bootloader, described in its datasheet,
--  section 2.8.5, and in pico-sdk's boot/picoboot.h. Called by Devices.Picoboot, which makes JSON and texts of the
--  steps.
--
--  The first sector is erased first and written last, after all others were compared. The boot ROM starts nothing
--  without it, so an upload that is broken off before that, or arrives damaged, leaves a Pico that shows up in
--  bootloader mode again. If writing or comparing the first sector fails, it is erased before Failed is answered,
--  provided that the Pico still takes commands.
--
--  SPARK: proved to have no run-time error and to come to an end in each call, whatever a Pico or the browser answers.
--  That it writes the image is tested, not proved.
package Picoboot_Uploads with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and its caller is not proved

   Page_Size   : constant := 256;               --  the unit of writing; a command may write several
   Sector_Size : constant := 4096;              --  what is erased at once

   Max_Length : constant := 2**30;              --  bytes of an image, whether or not it fits

   --  The whole pages that an image of this length takes, in bytes
   function Size_For (Length : Natural) return Natural is ((Length + Page_Size - 1) / Page_Size * Page_Size)
   with Pre => Length <= Max_Length;

   --  An upload of an image that takes Size bytes
   type Upload (Size : Natural) is limited private;

   -----------
   -- Steps --
   -----------

   type Stages is (None, Connect, Erase, Write, Compare, Start);

   type Kinds is
     (None,
      Too_Large,                                --  for the flash memory
      Not_Started,                              --  the program is written, but the Pico did not restart
      Stopped,                                  --  a transfer did not succeed, at Stage; Cause says why
      Damaged);                                 --  what the Pico holds is not what was sent

   type Causes is
     (Refused,                                  --  with the number of the error in Code, 0 if it is not known
      Too_Short,                                --  the Pico sent too little
      Silent,                                   --  it did not react in time
      Reported);                                --  what the browser said with the event Gone, see Is_Undoing

   --  Why an upload failed
   type Failure is record
      Kind  : Kinds := None;
      Stage : Stages := None;
      Cause : Causes := Refused;
      Code  : Byte := 0;
   end record;

   --  The next transfer:
   --     Reset     clear both halts and put the interface in order
   --     Reclaim   close the device and claim it anew, then as for Reset
   --     Send      send Packet (1 .. Length)
   --     Fetch     fetch up to Length bytes
   --     Status    ask for the status of the last command, 16 bytes
   --     Done      none: the program is written and started
   --     Failed    none: it did not work, see Why
   type Actions is (Reset, Reclaim, Send, Fetch, Status, Done, Failed);

   type Step is record
      Action : Actions := Failed;
      Undo   : Boolean := False;                --  with Reclaim: the upload has failed already
      Length : Natural range 0 .. Sector_Size := 0;
      Packet : Bytes (1 .. Sector_Size) := [others => 0];
      Stage  : Stages := None;                  --  None: there is nothing new to tell
      Sent   : Natural := 0;                    --  the progress: Sent of Whole
      Whole  : Positive := 1;
      Why    : Failure;
   end record;

   -------------
   -- Uploads --
   -------------

   --  What every operation needs and keeps
   function Is_Valid (U : Upload) return Boolean;

   --  Takes the image. The last page is filled with 16#FF#. Room is the size of the flash memory in bytes.
   procedure Load (U : in out Upload; Image : Bytes; Room : Natural)
   with
     Always_Terminates,
     Pre  => Image'Length <= Max_Length and then U.Size = Size_For (Image'Length),
     Post => Is_Valid (U);

   --  The upload has failed, and only the first sector is still erased. Whatever is Reported from now on is not the
   --  reason that Failed gives in the end; what was reported before may be.
   function Is_Undoing (U : Upload) return Boolean;

   --  How the last transfer ended: Start if there was none yet, Ok with the bytes that came in, Stall if the Pico
   --  refused it, Late if it took too long, Gone if the browser reported an error
   type Events is (Start, Ok, Stall, Late, Gone);

   --  Received matters only with Ok. An image that is larger than the flash memory is refused with Start.
   procedure Next (U : in out Upload; Event : Events; Received : Bytes; R : out Step)
   with Always_Terminates, Pre => Is_Valid (U), Post => Is_Valid (U);

private

   type Commands is (Exclusive, Reboot, Erase, Write, Exit_XIP, Read);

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
   type Transfers is (Preparing, Sending, Writing, Reading, Acknowledging, Asking_Why);

   type Upload (Size : Natural) is limited record
      Image    : Bytes (1 .. Size) := [others => 16#FF#];
      Length   : Natural := 0;                  --  of the image as it was given
      Room     : Natural := 0;
      Phase    : Phases := Connect;
      Sector   : Natural := 0;                  --  from 0 on
      Command  : Commands := Exclusive;
      Transfer : Transfers := Preparing;
      Second   : Boolean := False;              --  claimed for the second time
      Token    : Interfaces.Unsigned_32 := 1;   --  number of the next command
      Differs  : Boolean := False;              --  what was read is not what was written
      Undo     : Boolean := False;              --  erasing a first sector that may be damaged; Why says what happened
      Why      : Failure;
   end record;

   function Sectors (U : Upload) return Natural is
     (U.Size / Sector_Size + (if U.Size mod Sector_Size > 0 then 1 else 0));

   function Is_Undoing (U : Upload) return Boolean is (U.Undo);

   function Is_Valid (U : Upload) return Boolean is
     (U.Size <= Max_Length + Page_Size
      and then (if U.Phase in Counted then U.Sector < Sectors (U) else U.Sector = 0)
      and then (if U.Phase in Write_Rest | Compare_Rest then U.Sector > 0)
      and then (if U.Phase in Write_First | Compare_First then U.Sector = 0)
      and then (if U.Command in Read | Write then U.Phase in Counted)
      and then (if U.Transfer = Reading then U.Command = Read)
      and then (if U.Undo then U.Phase in Write_First | Compare_First));

end Picoboot_Uploads;
