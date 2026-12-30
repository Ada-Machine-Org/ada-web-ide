--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Octets; use Octets;

--  Upload to the Uno: STK500 version 1 (Atmel, application note AVR061), as its bootloaders speak it: optiboot at
--  115200 baud, the older ATmegaBOOT at 57600. Which one a board has shows only when it answers, so both rates are
--  tried. Called by Devices.STK500, which makes JSON and texts of the steps.
--
--  The first page is replaced by a jump to itself before anything else is written, and gets its real content last,
--  after all others were compared. So a program that arrived only in part does not run. An image of one page
--  goes there without the jump.
--
--  SPARK: proved to have no run-time error and to come to an end in each call, whatever a board or a cable sends, in
--  any portions. That it writes the image is tested, not proved.
package STK500_Uploads with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and its caller is not proved

   Page_Size : constant := 128;                 --  of the ATmega328P
   Room      : constant := 32_256;              --  flash without optiboot, which takes 512 bytes
   Old_Room  : constant := 30_720;              --  flash without ATmegaBOOT, which takes 2 KB

   Max_Length : constant := 2**30;              --  bytes of an image, whether or not it fits

   --  The whole pages that an image of this length takes, in bytes. An empty image takes one page.
   function Size_For (Length : Natural) return Positive is
     (Positive'Max (1, (Length + Page_Size - 1) / Page_Size) * Page_Size)
   with Pre => Length <= Max_Length;

   --  An upload of an image that takes Size bytes
   type Upload (Size : Positive) is limited private;

   -----------
   -- Steps --
   -----------

   type Stages is (None, Connect, Write, Compare, Start);

   type Kinds is
     (None,
      Too_Large,                                --  for Room
      Too_Large_For_Old,                        --  for Old_Room, and the older bootloader has answered
      Other_Chip,                               --  which says that it is Chip
      Never_Answered,
      Silent,                                   --  no answer any more
      Wrong_Answer,
      Damaged);                                 --  what the Uno holds is not what was sent

   --  What has become of the program that was on the Uno
   type Remains is (Untouched, Overwritten, Maybe_Replaced);

   --  Why an upload failed
   type Failure is record
      Kind : Kinds := None;
      Left : Remains := Untouched;              --  not told with Too_Large, Too_Large_For_Old and Other_Chip
      Chip : Bytes (1 .. 3) := [others => 0];
   end record;

   type Levels is (Unchanged, Low, High);

   Max_Packet : constant := Page_Size + 5;

   --  What to do, in this order: open the port at the rate Baud; set DTR and RTS to Signals; send Packet (1 .. Length);
   --  wait Pause milliseconds and throw away what arrives, or wait up to Wait milliseconds for bytes. What is 0 or
   --  Unchanged is not to be done.
   type Step is record
      Baud     : Natural := 0;
      Signals  : Levels := Unchanged;
      Length   : Natural range 0 .. Max_Packet := 0;
      Packet   : Bytes (1 .. Max_Packet) := [others => 0];
      Pause    : Natural := 0;
      Wait     : Natural := 0;
      Stage    : Stages := None;
      Progress : Natural range 0 .. 1000 := 0;  --  unless Stage is None; never goes back
      Done     : Boolean := False;              --  the program is written and started
      Why      : Failure;                       --  the upload has failed, unless Kind is None
   end record;

   -------------
   -- Uploads --
   -------------

   --  What every operation needs and keeps
   function Is_Valid (U : Upload) return Boolean;

   --  Takes the image. The last page is filled with 16#FF#.
   procedure Load (U : in out Upload; Image : Bytes)
   with
     Always_Terminates,
     Pre  => Image'Length <= Max_Length and then U.Size = Size_For (Image'Length),
     Post => Is_Valid (U);

   --  What has happened: the upload begins; bytes have arrived; nothing has arrived in the time given. Unknown is
   --  anything else, which the page never says.
   type Events is (Start, Data, Quiet, Unknown);

   --  Received matters only with Data. Whether the image fits is said here: Room at once, Old_Room when the older
   --  bootloader has answered.
   procedure Next (U : in out Upload; Event : Events; Received : Bytes; R : out Step)
   with Always_Terminates, Pre => Is_Valid (U), Post => Is_Valid (U);

private

   Max_Tries    : constant := 6;                --  three for each bootloader, until it is known which one is there
   Max_Attempts : constant := 3;
   Max_Restarts : constant := 2;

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

   type Upload (Size : Positive) is limited record
      Image    : Bytes (1 .. Size) := [others => 16#FF#];
      State    : States := Unload;
      Phase    : Phases := Write_First;
      Page     : Natural := 0;                  --  from 0 on
      Old      : Boolean := False;              --  talking to the older bootloader
      Tries    : Natural range 0 .. Max_Tries - 1 := 0;         --  resets without an answer
      Attempt  : Natural range 0 .. Max_Attempts := 0;          --  sync commands since the reset
      Restarts : Natural range 0 .. Max_Restarts := 0;          --  after the connection was there and got lost
      Touched  : Boolean := False;              --  the program that was there is gone
      Whole    : Boolean := False;              --  all of the new one may be there, so it may run
      Got      : Bytes (1 .. 256) := [others => 0];     --  the answer so far: Got (1 .. Count)
      Count    : Natural range 0 .. 256 := 0;
      At_Most  : Natural range 0 .. 1000 := 0;  --  the highest progress told so far, kept when an upload starts anew
   end record;

   function Pages (U : Upload) return Natural is (U.Size / Page_Size);
   function Fits (U : Upload) return Boolean is (U.Size <= Room);

   function Is_Valid (U : Upload) return Boolean is
     (U.Size mod Page_Size = 0
      and then U.Page < Pages (U)
      and then (if U.Phase in Block_First .. Compare_Rest then Pages (U) > 1));

end STK500_Uploads;
