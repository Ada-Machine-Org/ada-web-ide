--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling;
with Unicode_Tables;
use Unicode_Tables;

package body Unicode_Text with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of run-time errors

   function Units (S : String) return Natural is
      N : Natural := 0;
   begin
      for I in S'Range loop
         N := N + Units (S (I));
         pragma Loop_Invariant (N <= 2 * (I - S'First + 1));
      end loop;
      return N;
   end Units;

   --  Whether S is one character of white space beyond ASCII. The bytes are compared directly, without decoding.
   function Is_Wide_Space (S : String) return Boolean is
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
        when others => False)
   with Pre => S'Length > 0;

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

   Stray : constant := 16#11_0000#;

   --  A code point, or Stray plus a byte that belongs to no well-formed character
   subtype Code is Natural range 0 .. Stray + 16#FF#;
   type Code_List is array (Positive range <>) of Code;

   --  C in UTF-8, or the stray byte itself
   function Encode (C : Code) return String is
     (if C < 16#80#
      then [Character'Val (C)]
      elsif C < 16#800#
      then [Character'Val (16#C0# + C / 64), Character'Val (16#80# + C mod 64)]
      elsif C < 16#1_0000#
      then [Character'Val (16#E0# + C / 4096),
            Character'Val (16#80# + C / 64 mod 64),
            Character'Val (16#80# + C mod 64)]
      elsif C < Stray
      then [Character'Val (16#F0# + C / 2**18),
            Character'Val (16#80# + C / 4096 mod 64),
            Character'Val (16#80# + C / 64 mod 64),
            Character'Val (16#80# + C mod 64)]
      else [Character'Val (C - Stray)])
   with Post => Encode'Result'Length in 1 .. 4;

   --  What S begins with
   function First_Of (S : String) return Code
   with Pre => S'Length > 0, Post => Encode (First_Of'Result)'Length <= S'Length
   is
      Lead : constant Natural := Character'Pos (S (S'First));
      Size : constant Positive :=
        (case Lead is when 16#C0# .. 16#DF# => 2, when 16#E0# .. 16#EF# => 3, when others => 4);

      function Bits (I : Positive) return Natural is (Character'Pos (S (S'First + I)) mod 64)
      with Pre => I < S'Length;

      C : Natural;
   begin
      if Lead < 16#80# then
         return Lead;
      elsif Lead >= 16#C0# and then Size <= S'Length then
         C :=
           (case Size is
              when 2 => Lead mod 32 * 64 + Bits (1),
              when 3 => Lead mod 16 * 4096 + Bits (1) * 64 + Bits (2),
              when others => Lead mod 8 * 2**18 + Bits (1) * 4096 + Bits (2) * 64 + Bits (3));

         --  Well-formed is what encodes back to the same bytes: this rules out overlong forms and missing
         --  continuation bytes. Surrogates (U+D800 .. U+DFFF) pass, although UTF-8 does not allow them; they have no
         --  lower case and come out as they went in.
         if C < Stray and then Encode (C) = S (S'First .. S'First + (Size - 1)) then
            return C;
         end if;
      end if;
      return Stray + Lead;
   end First_Of;

   --  Lists and texts whose size is known only at the end: Data (1 .. Count) is used. The functions below return them
   --  as a whole, which makes them on the heap; a variable of this size would not fit on the stack for a long text.
   type Codes (Size : Natural) is record
      Count : Natural := 0;
      Data  : Code_List (1 .. Size) := [others => 0];
   end record;
   type Bytes (Size : Natural) is record
      Count : Natural := 0;
      Data  : String (1 .. Size) := [others => ' '];
   end record;

   --  The characters and stray bytes of S. Encoding each of them again gives S.
   function Decode (S : String) return Codes
   with Post => Decode'Result.Size = S'Length and then Decode'Result.Count <= S'Length
   is
      Done : Natural := 0;  --  bytes
   begin
      return R : Codes (S'Length) do
         while Done < S'Length loop
            pragma Loop_Invariant (R.Count <= Done);
            pragma Loop_Variant (Increases => Done);
            R.Count := R.Count + 1;
            R.Data (R.Count) := First_Of (S (S'First + Done .. S'Last));
            Done := Done + Encode (R.Data (R.Count))'Length;
         end loop;
      end return;
   end Decode;

   --  Binary search: the ranges of the tables are in ascending order and do not overlap. The proof does not need this,
   --  the right answer does.
   function Contains (L : Range_List; C : Natural) return Boolean is
      A : Integer := L'First;
      B : Integer := L'Last;
   begin
      while A <= B loop
         pragma Loop_Invariant (A >= L'First and then B <= L'Last);
         pragma Loop_Variant (Decreases => B - A);
         declare
            M : constant Integer := A + (B - A) / 2;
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

   --  The properties Cased and Case_Ignorable of the Unicode Standard, section 3.13. The tables begin at U+0080. A
   --  stray byte is beyond all ranges and has neither.
   function Is_Cased (C : Natural) return Boolean is
     (if C < 16#80# then Character'Val (C) in 'A' .. 'Z' | 'a' .. 'z' else Contains (Cased, C));
   function Is_Ignorable (C : Natural) return Boolean is
     (if C < 16#80# then Character'Val (C) in ''' | '.' | ':' | '^' | '`' else Contains (Case_Ignorable, C));

   --  Characters whose lower case is a single character that depends on nothing around it. With Step = 2, upper and
   --  lower case alternate in a range, and every other character stays as it is.
   function Lower_Of (C : Code) return Code is
      A : Integer := Unicode_Tables.Lower'First;
      B : Integer := Unicode_Tables.Lower'Last;
   begin
      if C < 16#80# then
         return (if Character'Val (C) in 'A' .. 'Z' then C + 32 else C);
      end if;
      while A <= B loop
         pragma Loop_Invariant (A >= Unicode_Tables.Lower'First and then B <= Unicode_Tables.Lower'Last);
         pragma Loop_Variant (Decreases => B - A);
         declare
            M : constant Integer := A + (B - A) / 2;
            L : Mapping renames Unicode_Tables.Lower (M);
         begin
            if C < L.First then
               B := M - 1;
            elsif C > L.Last then
               A := M + 1;
            else
               return (if (C - L.First) mod L.Step = 0 then L.To + (C - L.First) else C);
            end if;
         end;
      end loop;
      return C;
   end Lower_Of;

   --  A sigma that ends a word has a form of its own. This is the condition Final_Sigma of the Unicode Standard,
   --  section 3.13: a cased character stands before it and none behind it, where Case_Ignorable characters are skipped.
   function Ends_Word (P : Code_List; I : Positive) return Boolean
   with Pre => I in P'Range and then P'Last < Integer'Last
   is
      K : Integer := I - 1;
   begin
      while K >= P'First and then Is_Ignorable (P (K)) loop
         pragma Loop_Invariant (K < I);
         pragma Loop_Variant (Decreases => K);
         K := K - 1;
      end loop;
      if K < P'First or else not Is_Cased (P (K)) then
         return False;
      end if;
      K := I + 1;
      while K <= P'Last and then Is_Ignorable (P (K)) loop
         pragma Loop_Invariant (K > I);
         pragma Loop_Variant (Increases => K);
         K := K + 1;
      end loop;
      return K > P'Last or else not Is_Cased (P (K));
   end Ends_Word;

   --  Lower for any text. The two characters named here are those that the table cannot hold: U+0130 becomes two
   --  characters, and U+03A3 depends on its place.
   function Lower_Of (P : Code_List) return Bytes
   with
     Pre  => P'First = 1 and then P'Last <= Natural'Last / 4,
     Post => Lower_Of'Result.Count <= Lower_Of'Result.Size
   is
   begin
      return R : Bytes (4 * P'Length) do
         for I in P'Range loop
            pragma Loop_Invariant (R.Count <= 4 * (I - 1));
            declare
               T : constant String :=
                 (case P (I) is
                    when 16#130# => "i" & Encode (16#307#),
                    when 16#3A3# => Encode (if Ends_Word (P, I) then 16#3C2# else 16#3C3#),
                    when others => Encode (Lower_Of (P (I))));
            begin
               R.Data (R.Count + 1 .. R.Count + T'Length) := T;
               R.Count := R.Count + T'Length;
            end;
         end loop;
      end return;
   end Lower_Of;

   function Lower_Wide (S : String) return String
   with Pre => S'Length <= Natural'Last / 4
   is
      P : constant Codes := Decode (S);
      R : constant Bytes := Lower_Of (P.Data (1 .. P.Count));
   begin
      return R.Data (1 .. R.Count);
   end Lower_Wide;

   function Lower (S : String) return String is
     (if (for all C of S => C < Character'Val (16#80#)) then Ada.Characters.Handling.To_Lower (S) else Lower_Wide (S));

end Unicode_Text;
