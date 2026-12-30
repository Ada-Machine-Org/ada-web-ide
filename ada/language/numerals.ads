--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  The values of integer literals (RM 2.4) in the program that is being edited. Worlds uses them to report numbers
--  outside the range of their type.
--
--  Values are doubles, as numbers in JavaScript are: exact up to 2 ** 53, the nearest double beyond.
--
--  SPARK: proved is that Value has no run-time error for any string. That the value is right is not proved.
package Numerals with SPARK_Mode is

   type Number is new Long_Float;

   Not_A_Number : constant Number := -1.0;  --  no literal is negative

   Max_Length : constant := 10_000;  --  of a literal whose value is of interest, in characters; protects the stack

   --  Of an integer literal without an exponent, else Not_A_Number, also for one longer than Max_Length.
   --  Number'Last if the literal is too big for a Number.
   --  More is accepted than Ada allows: underscores may stand anywhere, and bases go up to 36, though digits only up
   --  to F. The value ends ahead of the first digit that is too big for the base, so 2#102# is 2, and is Not_A_Number
   --  if that is the first one. Base 0 counts as 10, as in parseInt of JavaScript.
   function Value (Image : String) return Number;

   --  False for Not_A_Number; Number'Last, which can stand for a literal that is too big, counts as finite.
   function Is_Finite (N : Number) return Boolean is (N >= 0.0 and then N <= Number'Last);

end Numerals;
