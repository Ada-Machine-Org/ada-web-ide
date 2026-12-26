--  SPDX-License-Identifier: AGPL-3.0-or-later
with Interfaces; use Interfaces;
with Esp_Digests;

package body Esp_Image is

   --  The number of Size bytes at Offset, counted from 0, low byte first
   function Word (B : Bytes; Offset : Unsigned_32; Size : Positive := 4) return Unsigned_32 is
      R : Unsigned_32 := 0;
   begin
      for I in reverse 0 .. Size - 1 loop
         R := Shift_Left (R, 8) or Unsigned_32 (B (B'First + Natural (Offset) + I));
      end loop;
      return R;
   end Word;

   --  RAM that a program may use while the ROM still works in the upper 128 KB,
   --  by its address for instructions and for data
   function In_RAM (Address, Size : Unsigned_32) return Boolean is
     ((Address in 16#4038_0000# .. 16#403B_FFFF# and then Size <= 16#403C_0000# - Address)
      or else (Address in 16#3FC8_0000# .. 16#3FCB_FFFF# and then Size <= 16#3FCC_0000# - Address));

   -----------
   -- Build --
   -----------

   --  An image is a header of 24 bytes; for each segment its address, its length and its data; zeros and a checksum, so
   --  that the length is a multiple of 16; and the SHA-256 of all that. The segments are the entries of the ELF file's
   --  program header table with type 1 (PT_LOAD) that have bytes in the file. Out_Bytes has 1024 bytes more than the
   --  ELF file, which is enough for all that is added if the segments do not overlap in the file.
   function Build (Elf : Bytes) return JSON.Value is
      Out_Bytes : Bytes (1 .. Elf'Length + 1024) := [others => 0];
      Last      : Natural := 0;
      Sum       : Byte := 16#EF#;               --  exclusive or of EF and the data of the segments
      Count     : Natural := 0;

      procedure Put (B : Byte) is
      begin
         Last := Last + 1;
         Out_Bytes (Last) := B;
      end Put;

      procedure Put_Word (W : Unsigned_32) is
      begin
         for I in 0 .. 3 loop
            Put (Byte (Shift_Right (W, 8 * I) and 16#FF#));
         end loop;
      end Put_Word;

      Entry_Point, Table, Entry_Size, Entries : Unsigned_32;
   begin
      --  ELF header: "\x7FELF" at 0, 32 bits and low byte first at 4, machine at 18 (243 is RISC-V)
      if Elf'Length < 52 or else Word (Elf, 0) /= 16#464C_457F# or else Word (Elf, 4, 2) /= 16#0101#
        or else Word (Elf, 18, 2) /= 243
      then
         raise Not_Loadable with "this is not a 32-bit RISC-V program";
      end if;
      Entry_Point := Word (Elf, 24);
      Table       := Word (Elf, 28);
      Entry_Size  := Word (Elf, 42, 2);
      Entries     := Word (Elf, 44, 2);

      --  Header; its second byte, the number of segments, follows below. Flash: DIO, 4 MB, 40 MHz
      Put (Magic); Put (0); Put (2); Put (16#20#);
      Put_Word (Entry_Point);
      Put (16#EE#);                                                  --  no pin for write protection
      Put (0); Put (0); Put (0);                                     --  drive strength of the flash pins
      Put (Chip); Put (0);
      Put (0); Put (0); Put (0); Put (16#FF#); Put (16#FF#);         --  any chip revision
      Put (0); Put (0); Put (0); Put (0);
      Put (1);                                                       --  a SHA-256 follows at the end

      --  Entries - 1 would wrap around if there are none
      for I in 0 .. Entries loop
         exit when I = Entries;
         declare
            --  In an entry: type at 0, place in the file at 4, physical address at 12, size in the file at 16
            P       : constant Unsigned_32 := Table + I * Entry_Size;
            From    : constant Unsigned_32 := Word (Elf, P + 4);
            Address : constant Unsigned_32 := Word (Elf, P + 12);
            Size    : constant Unsigned_32 := Word (Elf, P + 16);
            Whole   : constant Unsigned_32 := (Size + 3) / 4 * 4;
         begin
            if Word (Elf, P) = 1 and then Size > 0 then
               if not In_RAM (Address, Size) or else Address mod 4 /= 0 then
                  raise Not_Loadable with "part of the program lies outside the RAM the boot ROM can load";
               end if;
               Count := Count + 1;
               Put_Word (Address);
               Put_Word (Whole);
               for K in 0 .. Natural (Whole) - 1 loop
                  declare
                     B : constant Byte := (if K < Natural (Size) then Elf (Elf'First + Natural (From) + K) else 0);
                  begin
                     Sum := Sum xor B;
                     Put (B);
                  end;
               end loop;
            end if;
         end;
      end loop;
      if Count not in 1 .. 16 then
         raise Not_Loadable with "an image has 1 to 16 segments, this program" & Count'Image;
      end if;
      Out_Bytes (2) := Byte (Count);

      --  The checksum is the last byte of a block of 16
      while Last mod 16 /= 15 loop
         Put (0);
      end loop;
      Put (Sum);
      declare
         Digest : constant Bytes := Esp_Digests.SHA_256 (Out_Bytes (1 .. Last));
      begin
         Answer (Out_Bytes (1 .. Last) & Digest);
      end;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("size", Last + 32);
         R.Set ("entry", JSON.To_Value (JSON.Number (Entry_Point)));
         R.Set ("segments", Count);
      end return;
   end Build;

end Esp_Image;
