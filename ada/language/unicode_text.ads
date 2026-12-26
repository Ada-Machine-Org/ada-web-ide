--  SPDX-License-Identifier: AGPL-3.0-or-later

--  UTF-8 text as JavaScript sees it: how many UTF-16 units it has, what counts as white
--  space, and its lower case.
package Unicode_Text with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   function Units (C : Character) return Natural is  --  UTF-16 units that begin with this byte
     (case Character'Pos (C) is when 16#80# .. 16#BF# => 0, when 16#F0# .. 16#FF# => 2, when others => 1);
   function Units (S : String) return Natural
   with Pre => S'Length <= Natural'Last / 2, Post => Units'Result <= 2 * S'Length;

   function Space_At (S : String; I : Integer) return Natural  --  bytes of the white space that starts at I, or 0
   with
     Pre  => I >= S'First,
     Post =>
       Space_At'Result <= 3
       and then (if Space_At'Result > 0 then I <= S'Last and then Space_At'Result - 1 <= S'Last - I);
   function Space_Before (S : String; I : Integer) return Natural  --  bytes of the white space that ends before I, or 0
   with
     Pre  => I <= S'Last or else I - 1 <= S'Last,
     Post =>
       Space_Before'Result <= 3
       and then (if Space_Before'Result > 0 then I > S'First and then Space_Before'Result <= I - S'First);

   --  A byte that belongs to no well-formed character stays as it is.
   function Lower (S : String) return String
   with Pre => S'Length <= Natural'Last / 4;  --  no character becomes longer than four bytes

end Unicode_Text;
