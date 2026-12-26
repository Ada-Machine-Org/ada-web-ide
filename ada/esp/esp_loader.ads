--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;
with JSON;

package Esp_Loader is
   --  Writes an image to the flash memory of an ESP32-C3 through the serial loader in its boot ROM ("Serial Protocol"
   --  in the documentation of esptool). Called by Esp for src/device/esp.js.
   --  Only one upload at a time. Start and Next return a step, see Esp.
   --
   --  Order: the first sector is erased first and written last, after the rest was compared. The boot ROM starts
   --  nothing without it, so an upload that is broken off before that leaves no half program that runs. If writing
   --  or comparing the first sector fails, it is erased again before the step "failed", provided that the port is still
   --  there and the board still answers.

   function Start (Image : Bytes; Usb : Boolean) return JSON.Value;
   --  Begins an upload of Image, which is copied; one that was running is forgotten. The first step resets the chip
   --  into its loader. Usb: the port is the one in the chip, whose lines work differently from those of a USB-serial
   --  adapter. Constraint_Error if Image does not begin like one of Esp_Image.Build, is shorter than
   --  64 bytes, or is larger than 1 MB.

   function Next (Received : Bytes; Elapsed : Natural; Gone : Boolean) return JSON.Value;
   --  Received is what has arrived since the last step, in pieces of any size. Without bytes, the time to wait counts
   --  as over, whatever Elapsed (milliseconds) says; only after the restart is it Elapsed that counts.
   --  Gone: the port has disappeared. During the restart that is no failure.
   --  Program_Error if no upload is running, so also after a step "done" or "failed".

end Esp_Loader;
