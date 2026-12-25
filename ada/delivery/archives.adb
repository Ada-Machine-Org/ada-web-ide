--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Interfaces;            use Interfaces;

package body Archives is

   function CRC_32 (S : String) return Unsigned_32 is
      R : Unsigned_32 := not 0;
   begin
      for C of S loop
         R := R xor Character'Pos (C);
         for Bit in 1 .. 8 loop
            R := Shift_Right (R, 1) xor (if (R and 1) = 1 then 16#EDB8_8320# else 0);
         end loop;
      end loop;
      return not R;
   end CRC_32;

   function Little (V : Unsigned_32; Size : Positive) return String is
     [for I in 1 .. Size => Character'Val (Shift_Right (V, 8 * (I - 1)) and 255)];

   function Zip (Files : JSON.Value; Folder : String) return Bridge.Bytes is
      Data, List : Unbounded_String;
      New_Year   : constant String := Little (16#5C21_0000#, 4);          --  2026-01-01: the same project gives the same file
   begin
      for I in 1 .. Files.Length loop
         declare
            Path : constant String := Folder & "/" & Files.Name (I);
            Text : constant String := Files.Item (I).Str;
            --  version, flags (names are UTF-8), method (stored), time, checksum, sizes, length of the name, no extra field
            Head : constant String := Little (10, 2) & Little (16#800#, 2) & Little (0, 2) & New_Year & Little (CRC_32 (Text), 4)
              & Little (Text'Length, 4) & Little (Text'Length, 4) & Little (Path'Length, 2) & Little (0, 2);
         begin
            Append (List, "PK" & Character'Val (1) & Character'Val (2) & Little (10, 2) & Head & Little (0, 10 - 6) & Little (0, 2)
                          & Little (0, 4) & Little (Unsigned_32 (Length (Data)), 4) & Path);
            Append (Data, "PK" & Character'Val (3) & Character'Val (4) & Head & Path & Text);
         end;
      end loop;
      return Bridge.To_Bytes
        (To_String (Data & List) & "PK" & Character'Val (5) & Character'Val (6) & Little (0, 4)
         & Little (Unsigned_32 (Files.Length), 2) & Little (Unsigned_32 (Files.Length), 2)
         & Little (Unsigned_32 (Length (List)), 4) & Little (Unsigned_32 (Length (Data)), 4) & Little (0, 2));
   end Zip;

end Archives;
