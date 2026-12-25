--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The protocols of the boards: upload to the Uno (Devices.STK500) and the Pico (Devices.Picoboot), and what their
--  programs report (Devices.Monitor). Nothing here waits or touches a device. The page passes in what has happened and
--  is told what to do next; src/device/ does that with Web Serial and WebUSB.
with Bridge;
with JSON;

package Devices is

private

   --  The calls "start" give a number for the upload or connection; "next" and "feed" take it, "end" forgets it.
   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

end Devices;
