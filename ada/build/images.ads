--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  What objcopy and elf2uf2 do elsewhere: from the ELF file of the linker to the bytes in flash, and to files a person
--  can flash. ELF files are those for 32 bits, low byte first. Plans calls Make for a linked program. The image for
--  the ESP32-C3 is made by the module esp (Esp_Image).
--  Constraint_Error if an ELF file is cut off.
package Images is

   --  The boot ROM of the RP2040 would not run boot2, because its checksum is wrong.
   Not_Startable : exception;

   --  Adds to Result what is known of the program in Elf:
   --     flash, ram   bytes it takes; for the ESP32-C3 no flash, because the length of its image counts
   --     name         a name for the file: main.uf2, main.hex or main.bin
   --     frames       see Stack_Frames
   --     image        the length of the image in the bytes of the answer, which hold the image and behind it the file
   --                  to flash: UF2 or Intel HEX. Missing for the ESP32-C3, and then there are no bytes.
   --  Board is that of a kit.
   procedure Make (Board : String; Elf : Bridge.Bytes; Result : JSON.Value);

   --  The fixed stack frames of the subprograms, [{ size, name }], largest first, from what LLVM notes with
   --  -stack-size-section. The name is null if no symbol is there. Frames whose size depends on data are not in there.
   function Stack_Frames (Elf : Bridge.Bytes) return JSON.Value;

end Images;
