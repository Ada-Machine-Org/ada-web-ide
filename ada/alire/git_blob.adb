--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces; use Interfaces;
with Texts;

--  SHA-1 as in FIPS 180-4. The runtime for WebAssembly has no GNAT.SHA1.
package body Git_Blob is

   use Bridge;

   type Words is array (Natural range <>) of Unsigned_32;

   function Name (Data : Bytes) return String is
      Head  : constant Bytes := To_Bytes ("blob " & Texts.Image (Data'Length) & ASCII.NUL);
      Total : constant Natural := Head'Length + Data'Length;
      H     : Words (0 .. 4) := [16#67452301#, 16#EFCDAB89#, 16#98BADCFE#, 16#10325476#, 16#C3D2E1F0#];

      --  Blocks of 64 bytes, with the ending: after the bytes come 16#80#, zeros, and the length in bits as 8 bytes,
      --  high byte first, up to a full block. Byte_At computes this ending, so that Data need not be copied.
      Count : constant Positive := (Total + 9 + 63) / 64;

      function Byte_At (I : Natural) return Unsigned_32 is
        (if I < Head'Length then Unsigned_32 (Head (Head'First + I))
         elsif I < Total then Unsigned_32 (Data (Data'First + (I - Head'Length)))
         elsif I = Total then 16#80#
         elsif I < 64 * Count - 8 then 0
         else Unsigned_32 (Shift_Right (Unsigned_64 (Total) * 8, 8 * (64 * Count - 1 - I)) and 16#FF#));

      Hex : constant String := "0123456789abcdef";
   begin
      for B in 0 .. Count - 1 loop
         declare
            W             : Words (0 .. 79);
            A             : Unsigned_32 := H (0);
            B1            : Unsigned_32 := H (1);
            C             : Unsigned_32 := H (2);
            D             : Unsigned_32 := H (3);
            E             : Unsigned_32 := H (4);
            F, K, T, From : Unsigned_32;
         begin
            for I in 0 .. 15 loop
               W (I) := 0;
               for J in 0 .. 3 loop
                  From := Byte_At (64 * B + 4 * I + J);
                  W (I) := Shift_Left (W (I), 8) or From;
               end loop;
            end loop;
            for I in 16 .. 79 loop
               W (I) := Rotate_Left (W (I - 3) xor W (I - 8) xor W (I - 14) xor W (I - 16), 1);
            end loop;
            for I in W'Range loop
               case I / 20 is
                  when 0      => F := (B1 and C) or ((not B1) and D);
                                 K := 16#5A827999#;
                  when 1      => F := B1 xor C xor D;
                                 K := 16#6ED9EBA1#;
                  when 2      => F := (B1 and C) or (B1 and D) or (C and D);
                                 K := 16#8F1BBCDC#;
                  when others => F := B1 xor C xor D;
                                 K := 16#CA62C1D6#;
               end case;
               T := Rotate_Left (A, 5) + F + E + K + W (I);
               E := D;
               D := C;
               C := Rotate_Left (B1, 30);
               B1 := A;
               A := T;
            end loop;
            H := [H (0) + A, H (1) + B1, H (2) + C, H (3) + D, H (4) + E];
         end;
      end loop;
      return R : String (1 .. 40) do
         for I in R'Range loop
            R (I) := Hex (Natural (Shift_Right (H ((I - 1) / 8), 4 * (7 - (I - 1) mod 8)) and 15) + 1);
         end loop;
      end return;
   end Name;

end Git_Blob;
