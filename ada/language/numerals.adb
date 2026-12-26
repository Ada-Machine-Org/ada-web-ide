--  SPDX-License-Identifier: AGPL-3.0-or-later
with Interfaces;
use Interfaces;

package body Numerals with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of run-time errors

   subtype Byte is Natural range 0 .. 255;
   subtype Radix is Positive range 2 .. 36;

   function Digit (C : Character) return Byte is
     (case C is
        when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
        when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
        when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
        when others => 99);

   --  Up to the first character that is not a digit of this base; Not_A_Number if that
   --  is the first one, Number'Last if it is too big
   function Read (S : String; Base : Radix) return Number is
      Bytes : array (1 .. 128) of Byte := [others => 0];  --  the exact value, lowest first: rounding is for the end
      Count : Natural range 0 .. Bytes'Last := 0;
      Carry : Natural;
      From  : Positive;
      Head  : Unsigned_64 := 0;
      R     : Number;
   begin
      if S = "" or else Digit (S (S'First)) >= Base then
         return Not_A_Number;
      end if;
      for C of S loop
         exit when Digit (C) >= Base;
         Carry := Digit (C);
         for K in 1 .. Count loop
            pragma Loop_Invariant (Carry <= Base);
            Carry := Carry + Bytes (K) * Base;
            Bytes (K) := Carry mod 256;
            Carry := Carry / 256;
         end loop;
         if Carry > 0 and then Count = Bytes'Last then
            return Number'Last;
         elsif Carry > 0 then
            Count := Count + 1;
            Bytes (Count) := Carry;
         end if;
      end loop;

      --  Eight bytes have more bits than a Number; of the others it only matters whether they are zero.
      From := Integer'Max (1, Count - 7);
      for K in reverse From .. Count loop
         Head := Head * 256 + Unsigned_64 (Bytes (K));
      end loop;
      if (for some K in 1 .. From - 1 => Bytes (K) /= 0) then
         Head := Head or 1;
      end if;
      R := Number (Head);
      for K in 2 .. From loop
         pragma Loop_Invariant (R >= 0.0);
         if R > Number'Last / 256.0 then
            return Number'Last;
         end if;
         R := R * 256.0;
      end loop;
      return R;
   end Read;

   function Is_All_Below (S : String; Base : Positive) return Boolean is (for all C of S => Digit (C) < Base);

   function Value (Image : String) return Number is
      S    : String (1 .. Integer'Min (Image'Length, Max_Length)) := [others => ' '];
      N    : Natural := 0;
      Mark : Natural := 0;
      Base : Number;
   begin
      if Image'Length > Max_Length then
         return Not_A_Number;
      end if;
      for I in Image'Range loop
         if Image (I) /= '_' then
            N := N + 1;
            S (N) := Image (I);
            if S (N) = '#' and then Mark = 0 then
               Mark := N;
            end if;
         end if;
         pragma Loop_Invariant (N <= I - Image'First + 1 and then Mark <= N);
      end loop;
      if N = 0 or else Mark = 1 or else not Is_All_Below ((if Mark = 0 then S (1 .. N) else S (1 .. Mark - 1)), 10) then
         return Not_A_Number;
      elsif Mark = 0 then
         return Read (S (1 .. N), 10);
      elsif N - Mark < 2 or else S (N) /= '#' or else not Is_All_Below (S (Mark + 1 .. N - 1), 16) then
         return Not_A_Number;
      end if;
      Base := Read (S (1 .. Mark - 1), 10);
      return
        (if Base = 0.0
         then Read (S (Mark + 1 .. N - 1), 10)
         elsif Base not in 2.0 .. 36.0
         then Not_A_Number
         else Read (S (Mark + 1 .. N - 1), Integer (Base)));
   end Value;

end Numerals;
