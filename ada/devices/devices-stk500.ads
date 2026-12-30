--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  Upload to the Uno. Called by src/device/uno.js through Devices. What is sent when, and what the answers mean, is
--  decided in STK500_Uploads, which is proved; this package makes JSON and texts of its steps.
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
private package Devices.STK500 is

   --  Prepares an upload of Image, which is copied, to address 0, and returns its number. Whether the image fits is
   --  said by Next.
   function Start (Image : Bridge.Bytes) return Positive;

   --  Data matters only with "data". Constraint_Error if there is no upload Id.
   function Next (Id : Natural; Event : String; Data : Bridge.Bytes) return JSON.Value;

   --  Constraint_Error if there is no upload Id
   procedure Forget (Id : Natural);

end Devices.STK500;
