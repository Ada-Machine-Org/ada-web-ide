--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Upload to the Uno: STK500 version 1, as its bootloaders speak it (optiboot at 115200 baud, the older ATmegaBOOT at 57600).
--
--  Next takes what happened: "start", "data" with the bytes that arrived, or "quiet" if nothing arrived in the time given.
--  Its answer says what to do, in this order; what is missing is not to be done:
--     baud      open the port at this rate, after closing it if it is open
--     signals   set DTR and RTS to this
--     (bytes)   send the bytes of the answer
--     pause     wait this many milliseconds, throw away what arrives, then "quiet"
--     wait      wait this many milliseconds for bytes: "data" as soon as there are any, else "quiet"
--     done      the program is written and started
--     error     it did not work: { title, message }
--  step and at (0 .. 1000) are the progress.
with Bridge;
with JSON;

private package Devices.STK500 is

   Page_Size : constant := 128;                 --  of the ATmega328P
   Room      : constant := 32_256;              --  flash without optiboot, which takes 512 bytes
   Old_Room  : constant := 30_720;              --  flash without ATmegaBOOT, which takes 2 KB

   function Start (Image : Bridge.Bytes) return Positive;
   function Next (Id : Natural; Event : String; Data : Bridge.Bytes) return JSON.Value;
   procedure Forget (Id : Natural);

end Devices.STK500;
