--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  What a running program sends over its serial port, as rows for the monitor. Called by src/device/monitor.js
--  through Devices. The rows are found by Event_Streams, which is proved and describes the modes; this package makes
--  JSON of them.
--
--  A row is one of
--     { kind: "event", level: "Info", event: 4096, value: 2515 }
--     { kind: "event", level, event, value, name: "BME280.Ev_Timed_Out" }
--     { kind: "text", text }      { kind: "bytes", text: "0A FF" }
--  The value is signed, like the ones the sample sends. An event has a name only if it comes from a crate and the
--  source does not declare it.
private package Devices.Monitor is

   --  Args is { mode: "events", "text" or "hex", known: [numbers of events declared in the source], crates: [names] }.
   --  What is missing means "events" and empty lists. Constraint_Error for another mode. Returns the number of the
   --  monitor.
   function Start (Args : JSON.Value) return Positive;

   --  Takes bytes and the milliseconds since the ones before (0 if that is not known). Without bytes it only says how
   --  long nothing came. The answer is { rows: [...], pending: number of bytes that wait for more }. As long as pending
   --  is not 0, the caller has to come back after a while also without bytes; else the end of a text would never be
   --  shown. What waits is shown once Quiet is at least 50, or 400 if a known event seems to have begun; it is not
   --  joined with Data then. Constraint_Error if there is no monitor Id.
   function Feed (Id : Natural; Quiet : Integer; Data : Bridge.Bytes) return JSON.Value;

   --  Bytes that still wait are lost. Constraint_Error if there is no monitor Id.
   procedure Forget (Id : Natural);

end Devices.Monitor;
