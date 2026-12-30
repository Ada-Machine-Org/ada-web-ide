--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Octets; use Octets;

--  Writes an image to the flash memory of an ESP32-C3 through the serial loader in its boot ROM ("Serial Protocol"
--  in the documentation of esptool). Called by Esp for src/device/esp.js, which makes JSON and texts of the steps.
--
--  Order: the first sector is erased first and written last, after the rest was compared. The boot ROM starts
--  nothing without it, so an upload that is broken off before that leaves no half program that runs. If writing
--  or comparing the first sector fails, it is erased again before the step Failed, provided that the port is still
--  there and the board still answers.
--
--  SPARK: proved to have no run-time error and to come to an end in each call, whatever a board or a cable sends, in
--  any portions. That it writes the image is tested, not proved.
package Esp_Loader with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and its caller is not proved

   --  Of an image in bytes. The largest is far more than fits into the RAM.
   subtype Image_Size is Positive range 64 .. 1024 * 1024;

   --  An upload of an image with Size bytes. A new one is not running.
   type Upload (Size : Image_Size) is limited private;

   -----------
   -- Steps --
   -----------

   type States is (Go, Done, Failed);
   type Stages is (Connect, Erase, Write, Compare, Start);

   type Kinds is
     (None,
      No_Answer,                                --  to the greeting
      Other_Chip,                               --  Code is Espressif's number for it
      Unknown_Chip,                             --  it does not say which one it is
      Locked,                                   --  by its fuses, for programs that are signed or encrypted
      Silent,                                   --  no answer any more, at Stage
      Refused,                                  --  an answer with error Code, at Stage
      Damaged);                                 --  what the board holds is not what was sent

   --  Why an upload failed
   type Failure is record
      Kind  : Kinds := None;
      Stage : Stages := Connect;
      Code  : Byte := 0;
   end record;

   type Line_Setting is record
      DTR, RTS : Boolean := False;
      Ms       : Natural := 0;                  --  how long to wait then
   end record;
   type Line_Settings is array (Positive range <>) of Line_Setting;

   --  A command with a block of 1024 bytes in which every byte has to be escaped takes most.
   Max_Packet : constant := 2 * (8 + 16 + 1024) + 2;

   --  What to do next: set the lines one after the other, send the packet, and call Next with what arrives, or with
   --  nothing after Wait milliseconds, until State is no longer Go.
   type Step is record
      State   : States := Go;
      Stage   : Stages := Connect;
      Sent    : Natural := 0;                   --  the progress: Sent of Blocks
      Blocks  : Positive := 1;
      Count   : Natural range 0 .. 5 := 0;      --  Lines (1 .. Count), also with Failed, to start the old program again
      Lines   : Line_Settings (1 .. 5);
      Length  : Natural range 0 .. Max_Packet := 0;                  --  Packet (1 .. Length)
      Packet  : Bytes (1 .. Max_Packet) := [others => 0];
      Wait    : Natural := 0;
      Why     : Failure;                        --  with Failed
      Started : Boolean := False;               --  with Done: the board said that it starts the program
      Stuck   : Boolean := False;               --  with Done: it said that it is in its loader once more
   end record;

   -------------
   -- Uploads --
   -------------

   --  Next may be called: the upload has begun, and there was no step Done or Failed.
   function Is_Running (U : Upload) return Boolean;

   --  What every operation needs and keeps
   function Is_Valid (U : Upload) return Boolean;

   --  Begins the upload of Image. The first step resets the chip into its loader. Usb: the port is the one in the chip,
   --  whose lines work differently from those of a USB-serial adapter.
   procedure Start (U : in out Upload; Image : Bytes; Usb : Boolean; R : out Step)
   with
     Always_Terminates,
     Pre  => Image'Length = U.Size and then Image'Last < Positive'Last,
     Post => Is_Valid (U) and then Is_Running (U);

   --  Received is what has arrived since the last step, in pieces of any size. Without bytes, the time to wait counts
   --  as over, whatever Elapsed (milliseconds) says; only after the restart is it Elapsed that counts.
   --  Gone: the port has disappeared. During the restart that is no failure.
   procedure Next (U : in out Upload; Received : Bytes; Elapsed : Natural; Gone : Boolean; R : out Step)
   with
     Always_Terminates,
     Pre  => Is_Valid (U) and then Is_Running (U),
     Post => Is_Valid (U) and then Is_Running (U) = (R.State = Go);

private

   Sector : constant := 4096;
   Block  : constant := 1024;                   --  what the ROM takes at once

   --  What an upload does, one after the other. Begin_Rest, Write_Rest and Compare_Rest are left out if the image fits
   --  into the first sector. In each phase one command waits for its answer; in Restart only text is expected.
   --  Erase_Again is only entered by Give_Up.
   type Phases is
     (Idle, Greet, Identify, Calm_Watchdogs, Attach_Flash, Describe_Flash,
      Erase_First, Begin_Rest, Write_Rest, Compare_Rest, Begin_First, Write_First, Compare_First,
      Erase_Again,                              --  after a failure, a first sector that may be damaged
      Restart);

   type Commands is (Flash_Begin, Flash_Data, Sync, Write_Reg, Set_Params, Attach, Flash_MD5, Security_Info);

   Data_Tries : constant := 3;
   Sync_Tries : constant := 6;
   Attempts   : constant := 4;                  --  to reset the chip into its loader

   Register_Writes : constant := 6;             --  that calm the watchdogs

   type Upload (Size : Image_Size) is limited record
      Program : Bytes (1 .. Size) := [others => 0];
      Phase   : Phases := Idle;
      Is_Usb  : Boolean := False;
      Attempt : Positive range 1 .. Attempts := 1;                   --  resets so far
      Tries   : Natural range 0 .. Sync_Tries := 0;                  --  of the command that waits for its answer
      Index   : Natural := 0;                   --  block or register write in the present phase
      Waiting : Commands := Sync;
      Left    : Natural := 0;                   --  milliseconds until the answer is late
      Frame   : Bytes (1 .. 4096) := [others => 0];                  --  without its escapes
      Length  : Natural range 0 .. 4096 := 0;   --  of what has arrived of a frame
      Escaped : Boolean := False;               --  the last byte was DB, which changes the next one
      Heard   : String (1 .. 4096) := [others => ' '];               --  what the ROM says after the restart
      Said    : Natural range 0 .. 4096 := 0;
      Why     : Failure;                        --  what to say after Erase_Again
   end record;

   --  The image is written in two parts: the first sector (First bytes) and what follows it (Rest bytes)
   function Rest (U : Upload) return Natural is (Integer'Max (0, U.Size - Sector));
   function First (U : Upload) return Positive is (Positive'Min (U.Size, Sector));

   --  How many blocks Length bytes take
   function Blocks (Length : Natural) return Natural is ((Length + Block - 1) / Block)
   with Pre => Length <= Image_Size'Last;

   function Is_Running (U : Upload) return Boolean is (U.Phase /= Idle);

   function Is_Valid (U : Upload) return Boolean is
     (case U.Phase is
         when Calm_Watchdogs            => U.Index < Register_Writes,
         when Begin_Rest | Compare_Rest => U.Size > Sector,
         when Write_Rest                => U.Size > Sector and then U.Index < Blocks (Rest (U)),
         when Write_First               => U.Index < Blocks (First (U)),
         when others                    => True);

end Esp_Loader;
