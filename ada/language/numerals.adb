--  SPDX-License-Identifier: AGPL-3.0-or-later
package body Numerals is

   function Digit (C : Character) return Integer is
     (case C is
        when '0' .. '9' => Character'Pos (C) - Character'Pos ('0'),
        when 'a' .. 'f' => Character'Pos (C) - Character'Pos ('a') + 10,
        when 'A' .. 'F' => Character'Pos (C) - Character'Pos ('A') + 10,
        when others => 99);

   --  Up to the first character that is not a digit of this base; Not_A_Number if that
   --  is the first one
   function Read (S : String; Base : Positive) return Number is
      Exact   : Long_Long_Integer := 0;
      Is_Long : Boolean := False;
      R       : Number := 0.0;
   begin
      if S = "" or else Digit (S (S'First)) >= Base then
         return Not_A_Number;
      end if;
      for C of S loop
         exit when Digit (C) >= Base;
         if not Is_Long and then Exact > (Long_Long_Integer'Last - 35) / Long_Long_Integer (Base) then
            Is_Long := True;
            R := Number (Exact);
         end if;
         if Is_Long and then Base = 10 then  --  adding up digits would round more than once
            return (if S'Length > 300 then Number'Last else Number'Value (S & ".0"));
         elsif Is_Long then
            if R > Number'Last / Number (2 * Base) then
               return Number'Last;
            end if;
            R := R * Number (Base) + Number (Digit (C));
         else
            Exact := Exact * Long_Long_Integer (Base) + Long_Long_Integer (Digit (C));
         end if;
      end loop;
      return (if Is_Long then R else Number (Exact));
   end Read;

   function Is_All_Below (S : String; Base : Positive) return Boolean is (for all C of S => Digit (C) < Base);

   function Value (Image : String) return Number is
      S    : String (1 .. Image'Length);
      N    : Natural := 0;
      Mark : Natural := 0;
      Base : Number;
   begin
      for C of Image loop
         if C /= '_' then
            N := N + 1;
            S (N) := C;
            if C = '#' and then Mark = 0 then
               Mark := N;
            end if;
         end if;
      end loop;
      if N = 0 or else Mark = 1 or else not Is_All_Below ((if Mark = 0 then S (1 .. N) else S (1 .. Mark - 1)), 10) then
         return Not_A_Number;
      elsif Mark = 0 then
         return Read (S (1 .. N), 10);
      elsif N < Mark + 2 or else S (N) /= '#' or else not Is_All_Below (S (Mark + 1 .. N - 1), 16) then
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
