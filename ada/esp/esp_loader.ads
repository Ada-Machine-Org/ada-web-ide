--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Writes an image to the flash memory of an ESP32-C3 through the serial loader in its boot ROM.
--  Only one upload at a time. Start and Next return a step, see Esp.
--
--  Order: the first sector is erased first and written last, after the rest was compared. The boot ROM starts nothing
--  without it, so an upload that is broken off never leaves half a program that runs. If the first sector itself
--  is not found to be right, it is erased again.
with Bridge; use Bridge;
with JSON;

package Esp_Loader is
   function Start (Image : Bytes; Usb : Boolean) return JSON.Value;
   function Next (Received : Bytes; Elapsed : Natural; Gone : Boolean) return JSON.Value;
end Esp_Loader;
