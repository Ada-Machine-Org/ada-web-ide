--  SPDX-License-Identifier: AGPL-3.0-or-later

--  UTF-8 text as JavaScript sees it: how many UTF-16 units it has, what counts as white
--  space, and its lower case.
package Unicode_Text is

   function Units (C : Character) return Natural is  --  UTF-16 units that begin with this byte
     (case Character'Pos (C) is when 16#80# .. 16#BF# => 0, when 16#F0# .. 16#FF# => 2, when others => 1);
   function Units (S : String) return Natural;

   function Space_At (S : String; I : Integer) return Natural;  --  bytes of the white space that starts at I, or 0
   function Space_Before (S : String; I : Integer) return Natural;
           --  bytes of the white space that ends before I, or 0

   function Lower (S : String) return String;

end Unicode_Text;
