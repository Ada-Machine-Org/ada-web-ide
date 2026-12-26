--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge;
with JSON;

package Devices is
   --  The protocols of the boards: upload to the Uno (Devices.STK500) and the Pico (Devices.Picoboot), and what their
   --  programs report (Devices.Monitor). Nothing here waits or touches a device. The page passes in what has happened
   --  and is told what to do next; src/device/ does that with Web Serial and WebUSB.
   --
   --  Called by src/device/uno.js, pico.js and monitor.js. The ESP32-C3 has a module of its own, see Esp.
   --
   --  Call             Arguments                   Bytes            Answer
   --  stk500.start     null                        the image        id
   --  stk500.next      { id, event }               what arrived     what to do next, and bytes; see Devices.STK500
   --  stk500.end       { id }                                       null
   --  picoboot.start   { room }                    the image        id; room: size of the flash memory in bytes
   --  picoboot.next    { id, event, message }      what came in     the next transfer, and bytes; see Devices.Picoboot
   --  picoboot.end     { id }                                       null
   --  monitor.start    { mode, known, crates }                      id; see Devices.Monitor
   --  monitor.feed     { id, quiet }               what arrived     { rows, pending }; see Devices.Monitor
   --  monitor.end      { id }                                       null
   --
   --  An id is a number from 1 on, which is not used again. Each of the three protocols has its own numbers.
   --  What goes wrong with a board is an answer with "error". Exceptions mean a mistake of the caller:
   --  Constraint_Error "no call ..." for an unknown name and "no session ..." for an unknown id; JSON.Format_Error for
   --  an argument of a wrong kind.

private

   --  The calls "start" give a number for the upload or connection; "next" and "feed" take it, "end" forgets it.
   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

end Devices;
