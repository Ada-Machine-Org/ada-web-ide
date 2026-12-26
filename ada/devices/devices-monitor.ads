--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge;
with JSON;

private package Devices.Monitor is
   --  What a running program sends over its serial port, as rows for the monitor. Called by src/device/monitor.js
   --  through Devices.
   --
   --  Machine.Blocking.Log_Sink sends an event as 7 bytes: its level (0 .. 4), the number of the event (2 bytes, high
   --  byte first) and a value (4 bytes, high byte first). There is no mark where one begins. So a pause in the stream
   --  counts as a boundary, and until there was one, the numbers that the source declares tell where an event may
   --  begin. They also tell when a byte was lost: then a few events are read wrong before that is noticed. No level is
   --  a letter, so text can stand between events.
   --
   --  Modes: "events" finds events and shows what lies between them as text or, if it is none, as bytes. "text" shows
   --  lines, with a dot for each byte that is no character. "hex" shows 16 bytes a row.
   --
   --  A row is one of
   --     { kind: "event", level: "Info", event: 4096, value: 2515 }
   --     { kind: "event", level, event, value, name: "BME280.Ev_Timed_Out" }
   --     { kind: "text", text }      { kind: "bytes", text: "0A FF" }
   --  The value is signed, like the ones the sample sends. An event has a name only if it comes from a crate and the
   --  source does not declare it.

   function Start (Args : JSON.Value) return Positive;
   --  Args is { mode: "events", "text" or "hex", known: [numbers of events declared in the source], crates: [names] }.
   --  What is missing means "events" and empty lists. Constraint_Error for another mode. Returns the number of the
   --  monitor.

   function Feed (Id : Natural; Quiet : Integer; Data : Bridge.Bytes) return JSON.Value;
   --  Takes bytes and the milliseconds since the ones before (0 if that is not known). Without bytes it only says how
   --  long nothing came. The answer is { rows: [...], pending: number of bytes that wait for more }. As long as pending
   --  is not 0, the caller has to come back after a while also without bytes; else the end of a text would never be
   --  shown. What waits is shown once Quiet is at least 50, or 400 if a known event seems to have begun; it is not
   --  joined with Data then. Constraint_Error if there is no monitor Id.

   procedure Forget (Id : Natural);
   --  Bytes that still wait are lost. Constraint_Error if there is no monitor Id.

end Devices.Monitor;
