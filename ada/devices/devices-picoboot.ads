--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Upload to the Pico: PICOBOOT, the vendor interface of the RP2040's bootloader, described in its datasheet, section 2.8.5,
--  and in pico-sdk's boot/picoboot.h.
--
--  The first sector is erased first and written last, after all others were compared. The boot ROM starts nothing without it,
--  so an upload that is broken off, or arrives damaged, leaves a Pico that shows up in bootloader mode again.
--
--  Next takes how the last transfer ended: "start", "ok" with the bytes that came in, "stall" if the Pico refused it, "silent" if
--  it took too long, "gone" with what the browser said. Its answer has "do", the next transfer:
--     reset     clear both halts and put the interface in order
--     reclaim   close the device and claim it anew, then as for reset
--     out       send the bytes of the answer
--     in        fetch up to "length" bytes
--     status    ask for the status of the last command, 16 bytes
--     done      the program is written and started
--     error     it did not work: { title, message }
--  step and at (0.0 .. 1.0) are the progress, where there is any.
with Bridge;
with JSON;

private package Devices.Picoboot is

   function Start (Image : Bridge.Bytes; Room : Natural) return Positive;
   function Next (Id : Natural; Event, Message : String; Data : Bridge.Bytes) return JSON.Value;
   procedure Forget (Id : Natural);

end Devices.Picoboot;
