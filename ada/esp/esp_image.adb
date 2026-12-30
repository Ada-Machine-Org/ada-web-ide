--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces; use Interfaces;
with Esp_Digests;

package body Esp_Image with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   --  Size bytes at Offset, counted from 0, are in B
   function Has (B : Bytes; Offset, Size : Unsigned_32) return Boolean is
     (Size <= B'Length and then Offset <= B'Length - Size)
   with Pre => B'Length <= Max_Elf;

   --  The numbers of 2 and of 4 bytes at Offset, low byte first
   function Half_Word (B : Bytes; Offset : Unsigned_32) return Unsigned_32 is
     (Unsigned_32 (B (B'First + Natural (Offset))) + 256 * Unsigned_32 (B (B'First + (Natural (Offset) + 1))))
   with
     Pre  => B'Length <= Max_Elf and then Has (B, Offset, 2),
     Post => Half_Word'Result <= 16#FFFF#;
   function Word (B : Bytes; Offset : Unsigned_32) return Unsigned_32 is
     (Half_Word (B, Offset) + 2**16 * Half_Word (B, Offset + 2))
   with Pre => B'Length <= Max_Elf and then Has (B, Offset, 4);

   --  RAM that a program may use while the ROM still works above it, by its address for instructions and for data.
   --  Ada Machine's linker script has the same limit (__load_limit), and so has the bootloader of ESP-IDF.
   Load_Limit : constant := 16#4_AE00#;                             --  bytes from the start of the RAM
   function In_RAM (Address, Size : Unsigned_32) return Boolean is
     ((Address in 16#4038_0000# .. 16#4038_0000# + Load_Limit - 1
       and then Size <= 16#4038_0000# + Load_Limit - Address)
      or else (Address in 16#3FC8_0000# .. 16#3FC8_0000# + Load_Limit - 1
               and then Size <= 16#3FC8_0000# + Load_Limit - Address));

   -----------
   -- Build --
   -----------

   --  An image is a header of 24 bytes; for each segment its address, its length and its data; zeros and a checksum, so
   --  that the length is a multiple of 16; and the SHA-256 of all that. The segments are the sections of the ELF file that
   --  take up memory (SHF_ALLOC) and have bytes in the file. Its program headers do not count: the chip has the same RAM
   --  at two addresses, so the linker script leaves gaps, and the linker fills them with zeros, which would land on code.
   procedure Build
     (Elf         : Bytes;
      Image       : out Bytes;
      Length      : out Natural;
      Entry_Point : out Unsigned_32;
      Segments    : out Natural;
      Result      : out Results)
   is
      Room : constant Positive := Image'Last - 32;                   --  without the SHA-256
      Sum  : Byte := 16#EF#;                    --  exclusive or of EF and the data of the segments

      procedure Put (B : Byte)
      with Pre => Image'First = 1 and then Length < Room and then Room <= Image'Last, Post => Length = Length'Old + 1
      is
      begin
         Length := Length + 1;
         Image (Length) := B;
      end Put;

      procedure Put_Word (W : Unsigned_32)
      with Pre => Image'First = 1 and then Room <= Image'Last and then Length <= Room - 4,
           Post => Length = Length'Old + 4
      is
      begin
         for I in 0 .. 3 loop
            pragma Loop_Invariant (Length = Length'Loop_Entry + I);
            Put (Byte (Shift_Right (W, 8 * I) and 16#FF#));
         end loop;
      end Put_Word;

      Table, Entry_Size, Entries : Unsigned_32;
   begin
      Image := [others => 0];
      Length := 0;
      Entry_Point := 0;
      Segments := 0;

      --  ELF header: "\x7FELF" at 0, 32 bits and low byte first at 4, machine at 18 (243 is RISC-V)
      if Elf'Length < 52 or else Word (Elf, 0) /= 16#464C_457F# or else Half_Word (Elf, 4) /= 16#0101#
        or else Half_Word (Elf, 18) /= 243
      then
         Result := Not_RISC_V;
         return;
      end if;
      Entry_Point := Word (Elf, 24);
      Table       := Word (Elf, 32);
      Entry_Size  := Half_Word (Elf, 46);
      Entries     := Half_Word (Elf, 48);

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
         pragma Loop_Invariant (Length in 24 .. Room and then Entries <= 16#FFFF# and then Segments <= Natural (I));
         exit when I = Entries;
         declare
            --  In an entry: type at 4 (8 is NOBITS, only reserved), flags at 8 (2 is ALLOC), address at 12, place in the
            --  file at 16, size at 20. A place beyond 2 ** 32 wraps around; then P itself lies outside the file.
            P : constant Unsigned_32 := Table + I * Entry_Size;
            From, Address, Size, Whole : Unsigned_32;
            Start : Positive;                   --  where its bytes begin in Elf
         begin
            if not (Has (Elf, P, 4) and then Has (Elf, P + 4, 4) and then Has (Elf, P + 8, 4)
                    and then Has (Elf, P + 12, 4) and then Has (Elf, P + 16, 4) and then Has (Elf, P + 20, 4))
            then
               Result := Contradictory;
               return;
            end if;
            Address := Word (Elf, P + 12);
            From    := Word (Elf, P + 16);
            Size    := Word (Elf, P + 20);
            if Word (Elf, P + 4) /= 8 and then (Word (Elf, P + 8) and 2) /= 0 and then Size > 0 then
               if not In_RAM (Address, Size) or else Address mod 4 /= 0 then
                  Result := Outside_RAM;
                  return;
               end if;
               Whole := (Size + 3) / 4 * 4;
               if not Has (Elf, From, Size) or else Natural (Whole) + 8 > Room - Length then
                  Result := Contradictory;
                  return;
               end if;
               pragma Assert (Natural (From) <= Elf'Length - Natural (Size));
               Start := Elf'First + Natural (From);
               Segments := Segments + 1;
               Put_Word (Address);
               Put_Word (Whole);
               for K in 0 .. Natural (Whole) - 1 loop
                  pragma Loop_Invariant (Length = Length'Loop_Entry + K);
                  declare
                     B : constant Byte :=
                       (if K < Natural (Size) then Elf (Start + K) else 0);
                  begin
                     Sum := Sum xor B;
                     Put (B);
                  end;
               end loop;
            end if;
         end;
      end loop;
      if Segments not in 1 .. 16 then
         Result := Wrong_Count;
         return;
      end if;
      Image (2) := Byte (Segments);

      --  The checksum is the last byte of a block of 16
      while Length mod 16 /= 15 and then Length < Room loop
         pragma Loop_Variant (Increases => Length);
         Put (0);
      end loop;
      if Length = Room then
         Result := Contradictory;
         return;
      end if;
      Put (Sum);
      Image (Length + 1 .. Length + 32) := Esp_Digests.SHA_256 (Image (1 .. Length));
      Length := Length + 32;
      Result := Built;
   end Build;

end Esp_Image;
