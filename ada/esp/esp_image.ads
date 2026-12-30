--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Interfaces;
with Octets; use Octets;

--  From an ELF file to an image that the ESP32-C3's boot ROM loads from the start of the flash memory into RAM
--  ("Firmware Image Format" in the documentation of esptool). Called by Esp for src/compiler/driver.js; Esp_Loader
--  uses the constants to recognise an image and the chip.
--
--  SPARK: proved to have no run-time error, whatever is in the ELF file. That the image is right is tested, not proved.
package Esp_Image with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and its caller is not proved

   Magic : constant Byte := 16#E9#;             --  the first byte of an image
   Chip  : constant := 5;                       --  Espressif's number for the ESP32-C3

   Max_Elf : constant := 2**27;                 --  bytes of an ELF file

   --  The bytes that an image may have more than the ELF file: for its header, the heads of up to 16 segments, what
   --  fills them up, the checksum and the digest. Enough if the sections do not overlap in the file.
   More : constant := 1024 + 32;

   type Results is
     (Built,
      Not_RISC_V,                               --  no 32-bit RISC-V program
      Outside_RAM,                              --  a part is not in RAM that the ROM can load, or at no multiple of 4
      Wrong_Count,                              --  no parts, or more than 16
      Contradictory);                           --  the file is cut off, or its parts overlap

   --  Image (1 .. Length) is the image. Each section of the program goes to its address. Memory that the file
   --  only reserves (.bss) is not in the image; the start code of the program has to clear it.
   --  Entry_Point is the address where the program begins, Segments how many parts are loaded; with Wrong_Count too.
   procedure Build
     (Elf         : Bytes;
      Image       : out Bytes;
      Length      : out Natural;
      Entry_Point : out Interfaces.Unsigned_32;
      Segments    : out Natural;
      Result      : out Results)
   with
     Always_Terminates,
     Pre  => Elf'Length <= Max_Elf and then Image'First = 1 and then Image'Last = Elf'Length + More,
     Post => Length <= Image'Last;

end Esp_Image;
