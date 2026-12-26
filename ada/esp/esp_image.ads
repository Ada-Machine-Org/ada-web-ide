--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;
with JSON;

--  From an ELF file to an image that the ESP32-C3's boot ROM loads from the start of the flash memory into RAM
--  ("Firmware Image Format" in the documentation of esptool). Called by Esp for src/compiler/driver.js; Esp_Loader
--  uses the constants to recognise an image and the chip.
package Esp_Image is

   Magic : constant Byte := 16#E9#;             --  the first byte of an image
   Chip  : constant := 5;                       --  Espressif's number for the ESP32-C3

   --  Returns { size, entry, segments }: the length of the image in bytes, the address where the program begins, and
   --  how many parts are loaded. The image is the answer's bytes. Each part of the program goes to its physical
   --  address. Memory that the file only reserves (.bss) is not in the image; the start code of the program has to
   --  clear it.
   --  Not_Loadable: see below. Constraint_Error if the ELF file is cut off or contradicts itself.
   function Build (Elf : Bytes) return JSON.Value;

   --  Elf is no 32-bit RISC-V program, a part of it lies outside the RAM that the boot ROM can load or not at a
   --  multiple of 4, or it has no parts or more than 16
   Not_Loadable : exception;

end Esp_Image;
