--  SPDX-License-Identifier: AGPL-3.0-or-later

--  Numeric literals of the program that is being edited, with the precision of
--  JavaScript.
package Numerals with SPARK_Mode is

   type Number is new Long_Float;

   Not_A_Number : constant Number := -1.0;  --  no literal is negative

   function Value (Image : String) return Number;  --  of an integer literal without an exponent, else Not_A_Number
   function Is_Finite (N : Number) return Boolean is (N >= 0.0 and then N <= Number'Last);

end Numerals;
