--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Interfaces; use Interfaces;

package body Esp_Digests with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   type Words is array (Natural range <>) of Unsigned_32;

   --  Both digests work on blocks of 64 bytes: the data, 16#80#, zeros, and the length in bits.
   --  Size is the least multiple of 64 that has room for the data and the 9 bytes that always follow.
   --  SHA-256 has the high byte of the length first, MD5 the low byte.
   function Padded (Data : Bytes; Big_Endian : Boolean) return Bytes
   with
     Pre  => Data'Length <= Max_Length,
     Post => Padded'Result'First = 1 and then Padded'Result'Last in 64 .. Max_Length + 128
       and then Padded'Result'Last mod 64 = 0
   is
      Size : constant Positive := (Data'Length + 8) / 64 * 64 + 64;
      Bits : constant Unsigned_64 := Unsigned_64 (Data'Length) * 8;
   begin
      return R : Bytes (1 .. Size) := [others => 0] do
         R (1 .. Data'Length) := Data;
         R (Data'Length + 1) := 16#80#;
         for I in 0 .. 7 loop
            R (if Big_Endian then Size - I else Size - 7 + I) := Byte (Shift_Right (Bits, 8 * I) and 16#FF#);
         end loop;
      end return;
   end Padded;

   --  The 4 bytes from Place on
   function Word (B : Bytes; Place : Positive; Big_Endian : Boolean) return Unsigned_32 is
     (if Big_Endian
      then Shift_Left (Unsigned_32 (B (Place)), 24) or Shift_Left (Unsigned_32 (B (Place + 1)), 16)
        or Shift_Left (Unsigned_32 (B (Place + 2)), 8) or Unsigned_32 (B (Place + 3))
      else Shift_Left (Unsigned_32 (B (Place + 3)), 24) or Shift_Left (Unsigned_32 (B (Place + 2)), 16)
        or Shift_Left (Unsigned_32 (B (Place + 1)), 8) or Unsigned_32 (B (Place)))
   with Pre => B'First = 1 and then B'Last >= 4 and then Place <= B'Last - 3;

   --  The first 32 bits of the fractional parts of the cube roots of the first 64 primes
   K_256 : constant Words (0 .. 63) :=
     [16#428a2f98#, 16#71374491#, 16#b5c0fbcf#, 16#e9b5dba5#, 16#3956c25b#, 16#59f111f1#, 16#923f82a4#, 16#ab1c5ed5#,
      16#d807aa98#, 16#12835b01#, 16#243185be#, 16#550c7dc3#, 16#72be5d74#, 16#80deb1fe#, 16#9bdc06a7#, 16#c19bf174#,
      16#e49b69c1#, 16#efbe4786#, 16#0fc19dc6#, 16#240ca1cc#, 16#2de92c6f#, 16#4a7484aa#, 16#5cb0a9dc#, 16#76f988da#,
      16#983e5152#, 16#a831c66d#, 16#b00327c8#, 16#bf597fc7#, 16#c6e00bf3#, 16#d5a79147#, 16#06ca6351#, 16#14292967#,
      16#27b70a85#, 16#2e1b2138#, 16#4d2c6dfc#, 16#53380d13#, 16#650a7354#, 16#766a0abb#, 16#81c2c92e#, 16#92722c85#,
      16#a2bfe8a1#, 16#a81a664b#, 16#c24b8b70#, 16#c76c51a3#, 16#d192e819#, 16#d6990624#, 16#f40e3585#, 16#106aa070#,
      16#19a4c116#, 16#1e376c08#, 16#2748774c#, 16#34b0bcb5#, 16#391c0cb3#, 16#4ed8aa4a#, 16#5b9cca4f#, 16#682e6ff3#,
      16#748f82ee#, 16#78a5636f#, 16#84c87814#, 16#8cc70208#, 16#90befffa#, 16#a4506ceb#, 16#bef9a3f7#, 16#c67178f2#];

   -------------
   -- SHA_256 --
   -------------

   --  Follows FIPS 180-4, section 6.2.2: W is the message schedule, V has the working variables a .. h, H the digest so
   --  far
   function SHA_256 (Data : Bytes) return Bytes is
      P : constant Bytes := Padded (Data, Big_Endian => True);
      H : Words (0 .. 7) := [16#6a09e667#, 16#bb67ae85#, 16#3c6ef372#, 16#a54ff53a#,
                             16#510e527f#, 16#9b05688c#, 16#1f83d9ab#, 16#5be0cd19#];
      W : Words (0 .. 63) := [others => 0];
   begin
      for Block in 0 .. P'Length / 64 - 1 loop
         for I in 0 .. 15 loop
            pragma Loop_Invariant (True);  --  so that GNATprove does not unroll the loop
            W (I) := Word (P, 64 * Block + 4 * I + 1, Big_Endian => True);
         end loop;
         for I in 16 .. 63 loop
            W (I) := W (I - 16) + W (I - 7)
              + (Rotate_Right (W (I - 15), 7) xor Rotate_Right (W (I - 15), 18) xor Shift_Right (W (I - 15), 3))
              + (Rotate_Right (W (I - 2), 17) xor Rotate_Right (W (I - 2), 19) xor Shift_Right (W (I - 2), 10));
         end loop;
         declare
            V      : Words (0 .. 7) := H;
            T1, T2 : Unsigned_32;
         begin
            for I in 0 .. 63 loop
               T1 := V (7) + (Rotate_Right (V (4), 6) xor Rotate_Right (V (4), 11) xor Rotate_Right (V (4), 25))
                 + ((V (4) and V (5)) xor ((not V (4)) and V (6))) + K_256 (I) + W (I);
               T2 := (Rotate_Right (V (0), 2) xor Rotate_Right (V (0), 13) xor Rotate_Right (V (0), 22))
                 + ((V (0) and V (1)) xor (V (0) and V (2)) xor (V (1) and V (2)));
               V := [T1 + T2, V (0), V (1), V (2), V (3) + T1, V (4), V (5), V (6)];
            end loop;
            H := [for I in H'Range => H (I) + V (I)];
         end;
      end loop;
      return R : Bytes (1 .. 32) do
         for I in R'Range loop
            R (I) := Byte (Shift_Right (H ((I - 1) / 4), 8 * (3 - (I - 1) mod 4)) and 16#FF#);
         end loop;
      end return;
   end SHA_256;

   --  floor (2 ** 32 * abs (sin (I + 1))), with the angle in radians
   K_5 : constant Words (0 .. 63) :=
     [16#d76aa478#, 16#e8c7b756#, 16#242070db#, 16#c1bdceee#, 16#f57c0faf#, 16#4787c62a#, 16#a8304613#, 16#fd469501#,
      16#698098d8#, 16#8b44f7af#, 16#ffff5bb1#, 16#895cd7be#, 16#6b901122#, 16#fd987193#, 16#a679438e#, 16#49b40821#,
      16#f61e2562#, 16#c040b340#, 16#265e5a51#, 16#e9b6c7aa#, 16#d62f105d#, 16#02441453#, 16#d8a1e681#, 16#e7d3fbc8#,
      16#21e1cde6#, 16#c33707d6#, 16#f4d50d87#, 16#455a14ed#, 16#a9e3e905#, 16#fcefa3f8#, 16#676f02d9#, 16#8d2a4c8a#,
      16#fffa3942#, 16#8771f681#, 16#6d9d6122#, 16#fde5380c#, 16#a4beea44#, 16#4bdecfa9#, 16#f6bb4b60#, 16#bebfbc70#,
      16#289b7ec6#, 16#eaa127fa#, 16#d4ef3085#, 16#04881d05#, 16#d9d4d039#, 16#e6db99e5#, 16#1fa27cf8#, 16#c4ac5665#,
      16#f4292244#, 16#432aff97#, 16#ab9423a7#, 16#fc93a039#, 16#655b59c3#, 16#8f0ccc92#, 16#ffeff47d#, 16#85845dd1#,
      16#6fa87e4f#, 16#fe2ce6e0#, 16#a3014314#, 16#4e0811a1#, 16#f7537e82#, 16#bd3af235#, 16#2ad7d2bb#, 16#eb86d391#];

   --  By how many bits a step rotates, for each of the four rounds
   Turns : constant array (0 .. 3, 0 .. 3) of Natural :=
     [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]];

   ---------
   -- MD5 --
   ---------

   --  Follows RFC 1321, section 3.4, with the 64 steps in one loop: F is the function of the round, G the word of the
   --  block that the step uses. The registers change places after each step, so that every step can be written alike.
   function MD5 (Data : Bytes) return String is
      P     : constant Bytes := Padded (Data, Big_Endian => False);
      H     : Words (0 .. 3) := [16#67452301#, 16#efcdab89#, 16#98badcfe#, 16#10325476#];
      M     : Words (0 .. 15);
      Digit : constant String := "0123456789abcdef";
   begin
      for Block in 0 .. P'Length / 64 - 1 loop
         for I in M'Range loop
            pragma Loop_Invariant (True);  --  so that GNATprove does not unroll the loop
            M (I) := Word (P, 64 * Block + 4 * I + 1, Big_Endian => False);
         end loop;
         declare
            A : Unsigned_32 := H (0);
            B : Unsigned_32 := H (1);
            C : Unsigned_32 := H (2);
            D : Unsigned_32 := H (3);
            F : Unsigned_32;
            G : Natural;
         begin
            for I in 0 .. 63 loop
               case I / 16 is
                  when 0      => F := (B and C) or ((not B) and D); G := I;
                  when 1      => F := (D and B) or ((not D) and C); G := (5 * I + 1) mod 16;
                  when 2      => F := B xor C xor D;              G := (3 * I + 5) mod 16;
                  when others => F := C xor (B or not D);         G := 7 * I mod 16;
               end case;
               F := F + A + K_5 (I) + M (G);
               A := D; D := C; C := B;
               B := B + Rotate_Left (F, Turns (I / 16, I mod 4));
            end loop;
            H := [H (0) + A, H (1) + B, H (2) + C, H (3) + D];
         end;
      end loop;
      return R : String (1 .. 32) := [others => '0'] do
         for I in 0 .. 15 loop
            declare
               X : constant Natural := Natural (Shift_Right (H (I / 4), 8 * (I mod 4)) and 16#FF#);
            begin
               R (2 * I + 1) := Digit (X / 16 + 1);
               R (2 * I + 2) := Digit (X mod 16 + 1);
            end;
         end loop;
      end return;
   end MD5;

end Esp_Digests;
