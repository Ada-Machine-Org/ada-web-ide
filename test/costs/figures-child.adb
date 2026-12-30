--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

package body Figures.Child is
   procedure Exchange is new Swap (Integer) with No_Inline;

   procedure Add (N : Integer) is
   begin
      Figures.Add (N, N + 1);
      Sink := N;
   end Add;

   procedure Deep (N : Integer) is
      A : Integer := N;
      B : Integer := Sink;
   begin
      Exchange (A, B);
      Child.Add (A);
      Large (B);
      Sink := A;
   end Deep;
end Figures.Child;
