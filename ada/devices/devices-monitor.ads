--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What a running program sends over its serial port, as rows for the monitor.
--
--  Machine.Blocking.Log_Sink sends an event as 7 bytes: its level (0 .. 4), the number of the event (2 bytes, high byte
--  first) and a value (4 bytes, high byte first). There is no mark where one begins. So a pause in the stream counts as a
--  boundary, and until there was one, the numbers that the source declares tell where an event may begin. They also tell
--  when a byte was lost: then a few events are read wrong before that is noticed. No level is a letter, so text can stand
--  between events.
--
--  Start takes { mode: "events", "text" or "hex", known: [numbers of events declared in the source], crates: [names] }.
--  Feed takes bytes and the milliseconds since the ones before; without bytes it only says how long nothing came.
--  Its answer is { rows: [...], pending: bytes that wait for more }. A row is one of
--     { kind: "event", level: "Info", event: 4096, value: 2515 }     the value signed, like the ones the sample sends;
--                                                                    name: for an event of a crate that has no declaration
--     { kind: "text", text }      { kind: "bytes", text: "0A FF" }
with Bridge;
with JSON;

private package Devices.Monitor is

   function Start (Args : JSON.Value) return Positive;
   function Feed (Id : Natural; Quiet : Integer; Data : Bridge.Bytes) return JSON.Value;
   procedure Forget (Id : Natural);

end Devices.Monitor;
