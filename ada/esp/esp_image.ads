--  SPDX-License-Identifier: AGPL-3.0-or-later
--  From an ELF file to an image that the ESP32-C3's boot ROM loads from the start of the flash memory into RAM.
with Bridge; use Bridge;
with JSON;

package Esp_Image is

   Magic : constant Byte := 16#E9#;
   Chip  : constant := 5;                       --  Espressif's number for the ESP32-C3

   function Build (Elf : Bytes) return JSON.Value;    --  the image is the answer's bytes

   Not_Loadable : exception;

end Esp_Image;
