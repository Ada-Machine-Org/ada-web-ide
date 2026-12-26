--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge;
with JSON;

private package Devices.Picoboot is
   --  Upload to the Pico: PICOBOOT, the vendor interface of the RP2040's bootloader, described in its datasheet,
   --  section 2.8.5, and in pico-sdk's boot/picoboot.h. Called by src/device/pico.js through Devices.
   --
   --  The first sector is erased first and written last, after all others were compared. The boot ROM starts nothing
   --  without it, so an upload that is broken off before that, or arrives damaged, leaves a Pico that shows up in
   --  bootloader mode again. If writing or comparing the first sector fails, it is erased before "error" is answered,
   --  provided that the Pico still takes commands.
   --
   --  Next takes how the last transfer ended: "start", "ok" with the bytes that came in, "stall" if the Pico refused
   --  it, "silent" if it took too long, "gone" with what the browser said. Its answer has "do", the next transfer:
   --     reset     clear both halts and put the interface in order
   --     reclaim   close the device and claim it anew, then as for reset. With undo: true, the upload has failed
   --               already, and whatever goes wrong here has to come back as "gone" or "silent": Next knows the error
   --               to tell.
   --     out       send the bytes of the answer
   --     in        fetch up to "length" bytes
   --     status    ask for the status of the last command, 16 bytes
   --     done      the program is written and started
   --     error     it did not work: { title, message }
   --  step ("Connect", "Erase", "Write", "Compare", "Start") and at (0.0 .. 1.0) are the progress, where there is any.
   --  After done or error, only Forget may follow.

   function Start (Image : Bridge.Bytes; Room : Natural) return Positive;
   --  Prepares an upload of Image, which is copied, to the start of the flash memory, and returns its number.
   --  Room is the size of the flash memory in bytes; an image that is larger is refused by Next ("start").

   function Next (Id : Natural; Event, Message : String; Data : Bridge.Bytes) return JSON.Value;
   --  Message matters only with "gone", Data only with "ok". Constraint_Error if there is no upload Id.

   procedure Forget (Id : Natural);
   --  Constraint_Error if there is no upload Id

end Devices.Picoboot;
