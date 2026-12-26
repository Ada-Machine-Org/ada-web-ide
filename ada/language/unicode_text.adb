--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Handling;
with Unicode_Tables;
use Unicode_Tables;

package body Unicode_Text is

   function Units (S : String) return Natural is
      N : Natural := 0;
   begin
      for C of S loop
         N := N + Units (C);
      end loop;
      return N;
   end Units;

   function Is_Wide_Space (S : String) return Boolean is  --  one character beyond ASCII
     (case S (S'First) is
        when Character'Val (16#C2#) => S'Length = 2 and then S (S'Last) = Character'Val (16#A0#),
        when Character'Val (16#E1#) =>
          S'Length = 3 and then S (S'First + 1) = Character'Val (16#9A#) and then S (S'Last) = Character'Val (16#80#),
        when Character'Val (16#E2#) =>
          S'Length = 3
            and then (case S (S'First + 1) is
                        when Character'Val (16#80#) =>
                          Character'Pos (S (S'Last)) in 16#80# .. 16#8A# | 16#A8# | 16#A9# | 16#AF#,
                        when Character'Val (16#81#) => S (S'Last) = Character'Val (16#9F#),
                        when others => False),
        when Character'Val (16#E3#) =>
          S'Length = 3 and then S (S'First + 1) = Character'Val (16#80#) and then S (S'Last) = Character'Val (16#80#),
        when Character'Val (16#EF#) =>
          S'Length = 3 and then S (S'First + 1) = Character'Val (16#BB#) and then S (S'Last) = Character'Val (16#BF#),
        when others => False);

   function Space_At (S : String; I : Integer) return Natural is
   begin
      if I > S'Last then
         return 0;
      elsif S (I) in ' ' | ASCII.HT .. ASCII.CR then
         return 1;
      elsif S (I) < Character'Val (16#80#) then
         return 0;
      elsif I < S'Last and then Is_Wide_Space (S (I .. I + 1)) then
         return 2;
      elsif I < S'Last - 1 and then Is_Wide_Space (S (I .. I + 2)) then
         return 3;
      else
         return 0;
      end if;
   end Space_At;

   function Space_Before (S : String; I : Integer) return Natural is
   begin
      if I <= S'First then
         return 0;
      elsif S (I - 1) < Character'Val (16#80#) then
         return Boolean'Pos (S (I - 1) in ' ' | ASCII.HT .. ASCII.CR);
      elsif I - 2 >= S'First and then Is_Wide_Space (S (I - 2 .. I - 1)) then
         return 2;
      elsif I - 3 >= S'First and then Is_Wide_Space (S (I - 3 .. I - 1)) then
         return 3;
      else
         return 0;
      end if;
   end Space_Before;

   type Code_Points is array (Positive range <>) of Natural;

   function Decode (S : String) return Code_Points is
      R : Code_Points (1 .. S'Length) := [others => 0];
      N : Natural := 0;
   begin
      for C of S loop
         declare
            B : constant Natural := Character'Pos (C);
         begin
            if B in 16#80# .. 16#BF# and then N > 0 then
               R (N) := R (N) * 64 + B - 16#80#;
            else
               N := N + 1;
               R (N) :=
                 (if B < 16#80#
                  then B
                  elsif B < 16#E0#
                  then B - 16#C0#
                  elsif B < 16#F0#
                  then B - 16#E0#
                  else B - 16#F0#);
            end if;
         end;
      end loop;
      return R (1 .. N);
   end Decode;

   function Encode (C : Natural) return String is
     (if C < 16#80#
      then [Character'Val (C)]
      elsif C < 16#800#
      then [Character'Val (16#C0# + C / 64), Character'Val (16#80# + C mod 64)]
      elsif C < 16#1_0000#
      then [Character'Val (16#E0# + C / 4096),
            Character'Val (16#80# + C / 64 mod 64),
            Character'Val (16#80# + C mod 64)]
      else [Character'Val (16#F0# + C / 2**18),
            Character'Val (16#80# + C / 4096 mod 64),
            Character'Val (16#80# + C / 64 mod 64),
            Character'Val (16#80# + C mod 64)]);

   function Contains (L : Range_List; C : Natural) return Boolean is
      A : Integer := L'First;
      B : Integer := L'Last;
   begin
      while A <= B loop
         declare
            M : constant Integer := (A + B) / 2;
         begin
            if C < L (M).First then
               B := M - 1;
            elsif C > L (M).Last then
               A := M + 1;
            else
               return True;
            end if;
         end;
      end loop;
      return False;
   end Contains;

   function Is_Cased (C : Natural) return Boolean is
     (if C < 16#80# then Character'Val (C) in 'A' .. 'Z' | 'a' .. 'z' else Contains (Cased, C));
   function Is_Ignorable (C : Natural) return Boolean is
     (if C < 16#80# then Character'Val (C) in ''' | '.' | ':' | '^' | '`' else Contains (Case_Ignorable, C));

   function Lower_Of (C : Natural) return Natural is
      A : Integer := Unicode_Tables.Lower'First;
      B : Integer := Unicode_Tables.Lower'Last;
   begin
      while A <= B loop
         declare
            M : constant Integer := (A + B) / 2;
            L : Mapping renames Unicode_Tables.Lower (M);
         begin
            if C < L.First then
               B := M - 1;
            elsif C > L.Last then
               A := M + 1;
            else
               return (if (C - L.First) mod L.Step = 0 then C + L.Offset else C);
            end if;
         end;
      end loop;
      return C;
   end Lower_Of;

   function Lower_Wide (S : String) return String is
      P : constant Code_Points := Decode (S);

      --  A sigma that ends a word has a form of its own.
      function Ends_Word (I : Positive) return Boolean is
         K : Integer := I - 1;
      begin
         while K >= P'First and then Is_Ignorable (P (K)) loop
            K := K - 1;
         end loop;
         if K < P'First or else not Is_Cased (P (K)) then
            return False;
         end if;
         K := I + 1;
         while K <= P'Last and then Is_Ignorable (P (K)) loop
            K := K + 1;
         end loop;
         return K > P'Last or else not Is_Cased (P (K));
      end Ends_Word;

      R : String (1 .. 4 * P'Length);
      N : Natural := 0;
      procedure Put (T : String) is
      begin
         R (N + 1 .. N + T'Length) := T;
         N := N + T'Length;
      end Put;
   begin
      for I in P'Range loop
         case P (I) is
            when 16#41# .. 16#5A# =>
               Put ([Character'Val (P (I) + 32)]);
            when 0 .. 16#40# | 16#5B# .. 16#7F# =>
               Put ([Character'Val (P (I))]);
            when 16#130# =>
               Put ("i" & Encode (16#307#));
            when 16#3A3# =>
               Put (Encode (if Ends_Word (I) then 16#3C2# else 16#3C3#));
            when others =>
               Put (Encode (Lower_Of (P (I))));
         end case;
      end loop;
      return R (1 .. N);
   end Lower_Wide;

   function Lower (S : String) return String is
     (if (for all C of S => C < Character'Val (16#80#)) then Ada.Characters.Handling.To_Lower (S) else Lower_Wide (S));

end Unicode_Text;
