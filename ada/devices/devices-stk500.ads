--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge;
with JSON;

private package Devices.STK500 is
   --  Upload to the Uno: STK500 version 1 (Atmel, application note AVR061), as its bootloaders speak it: optiboot at
   --  115200 baud, the older ATmegaBOOT at 57600. Which one a board has shows only when it answers, so both rates are
   --  tried. Called by src/device/uno.js through Devices.
   --
   --  The first page is replaced by a jump to itself before anything else is written, and gets its real content last,
   --  after all others were compared. So a program that arrived only in part does not run. An image of one page
   --  goes there without the jump.
   --
   --  Next takes what happened: "start", "data" with the bytes that arrived, or "quiet" if nothing arrived in the time
   --  given. Its answer says what to do, in this order; what is missing is not to be done:
   --     baud      open the port at this rate, after closing it if it is open
   --     signals   set DTR and RTS to this
   --     (bytes)   send the bytes of the answer
   --     pause     wait this many milliseconds, throw away what arrives, then "quiet"
   --     wait      wait this many milliseconds for bytes: "data" as soon as there are any, else "quiet"
   --     done      the program is written and started
   --     error     it did not work: { title, message }
   --  step ("Connect", "Write", "Compare", "Start") and at (0 .. 1000) are the progress, where there is any; at never
   --  goes back. After done or error, only Forget may follow.

   Page_Size : constant := 128;                 --  of the ATmega328P
   Room      : constant := 32_256;              --  flash without optiboot, which takes 512 bytes
   Old_Room  : constant := 30_720;              --  flash without ATmegaBOOT, which takes 2 KB

   function Start (Image : Bridge.Bytes) return Positive;
   --  Prepares an upload of Image, which is copied, to address 0, and returns its number. The last page is filled with
   --  16#FF#; an empty image is one page of that. Whether the image fits is said by Next: Room by "start", Old_Room
   --  once the older bootloader has answered.

   function Next (Id : Natural; Event : String; Data : Bridge.Bytes) return JSON.Value;
   --  Data matters only with "data". Constraint_Error if there is no upload Id.

   procedure Forget (Id : Natural);
   --  Constraint_Error if there is no upload Id

end Devices.STK500;
