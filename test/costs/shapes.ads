--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  What is special in programs for RISC-V; test/costs/check.mjs also runs them. Does not fit on the Uno.
package Shapes is
   procedure Choose (N : Integer) with No_Inline;                    --  jumps through a table
   procedure Page (N : Integer) with No_Inline;                      --  4000 bytes of variables, more than addi can add
   procedure Lined_Up (N : Integer) with No_Inline;                  --  a variable at a multiple of 64
   procedure Last (N : Integer) with No_Inline;                      --  ends with a jump to another one
   procedure Hand_Over (N : Integer) with No_Inline;                 --  ends with a jump to an unknown one
   function Ratio (A, B : Float) return Float with No_Inline;
   function Ratio (A, B : Long_Float) return Long_Float with No_Inline;
   function Ratio (A, B : Long_Long_Integer) return Long_Long_Integer with No_Inline;
   procedure Say (N : Integer) with No_Inline;                       --  text
   function Ping (N : Integer) return Integer with No_Inline;         --  this one and the next end with jumps to each other
   function Pong (N : Integer) return Integer with No_Inline;
   procedure All_Of_Them (N : Integer);
end Shapes;
