--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

package body Figures is
   type Block is array (Positive range <>) of Integer with Volatile_Components;

   procedure Leaf (N : Integer) is
   begin
      Sink := N;
   end Leaf;

   procedure Add (N : Integer) is
   begin
      Sink := Sink + N;
   end Add;

   procedure Add (N : Count) is
   begin
      for I in 1 .. N loop
         Sink := Sink + 1;
      end loop;
   end Add;

   procedure Add (A, B : Integer) is
   begin
      Add (A);
      Add (B);
      Sink := A;
   end Add;

   function Add (N : Integer) return Integer is
   begin
      Leaf (N);
      return Sink + 1;
   end Add;

   function "+" (A : Count; B : Boolean) return Count is
   begin
      Leaf (Integer (A mod 100));
      return (if B then A + Count'(1) else A);
   end "+";

   procedure Outer (N : Integer) is
      Total : Integer := N;
      procedure Inner (K : Integer) is
         procedure Innermost with No_Inline;
         procedure Innermost is
         begin
            Total := Total + K;
            Leaf (Total);
         end Innermost;
      begin
         Innermost;
         Total := Total + Sink;
      end Inner;
   begin
      Inner (1);
      declare
         procedure Inner (K : Boolean) with No_Inline;
         procedure Inner (K : Boolean) is
         begin
            Total := (if K then Total else Sink);
         end Inner;
      begin
         Inner (Sink > 3);
      end;
      Inner (Total);
      Sink := Total;
   end Outer;

   function Again (N : Integer) return Integer is
   begin
      if N <= 0 then
         return Sink;
      end if;
      Sink := N;
      return Again (N - 1) + Sink * Again (N - 2);
   end Again;

   procedure Even (N : Integer) is
   begin
      Sink := N;
      if N > 0 then
         Odd (N - 1);
         Sink := 0;
      end if;
   end Even;

   procedure Odd (N : Integer) is
   begin
      Sink := N;
      if N > 0 then
         Even (N - 1);
         Sink := 1;
      end if;
   end Odd;

   procedure Large (N : Integer) is
      B : Block (1 .. 200);
   begin
      for I in B'Range loop
         B (I) := N;
      end loop;
      Leaf (B (7));
      Sink := B (3);
   end Large;

   procedure Sized (N : Positive) is
      B : Block (1 .. N);
   begin
      for I in B'Range loop
         B (I) := N;
      end loop;
      Leaf (B (N));
      Sink := B (1);
   end Sized;

   procedure Never_Called (N : Integer) is
   begin
      Sink := N * 3;
   end Never_Called;

   procedure Through (C : Callback; N : Integer) is
   begin
      C (N);
      Sink := N;
   end Through;

   package body Counters is
      procedure Bump (N : Integer) is
      begin
         for I in 1 .. N loop
            Sink := Sink + Step;
         end loop;
      end Bump;
   end Counters;

   procedure Swap (A, B : in out Item) is
      T : constant Item := A;
   begin
      A := B;
      B := T;
   end Swap;

   procedure Act (R : in out Root) is
   begin
      R.V := R.V + Sink;
   end Act;

   overriding procedure Act (R : in out Child_Kind) is
   begin
      R.V := R.V - Sink;
      Leaf (R.V);
   end Act;

   procedure Any (R : in out Root'Class) is
   begin
      R.Act;
      Sink := R.V;
   end Any;
end Figures;
