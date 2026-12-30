--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  Shapes of subprograms whose costs test/costs.test.mjs looks up.
package Figures is
   type Count is range 0 .. 1_000_000;
   Sink : Integer := 0 with Volatile;

   procedure Add (N : Integer) with No_Inline;                       --  overloads: by type, by number, as function
   procedure Add (N : Count) with No_Inline;
   procedure Add (A, B : Integer) with No_Inline;
   function Add (N : Integer) return Integer with No_Inline;
   function "+" (A : Count; B : Boolean) return Count;

   procedure Outer (N : Integer);                     --  holds nested ones
   function Again (N : Integer) return Integer with No_Inline;       --  calls itself
   procedure Even (N : Integer) with No_Inline;                      --  call each other
   procedure Odd (N : Integer) with No_Inline;
   procedure Large (N : Integer) with No_Inline;                     --  400 bytes of variables
   procedure Sized (N : Positive) with No_Inline;                    --  variables whose size is data
   procedure Leaf (N : Integer) with No_Inline;
   procedure Never_Called (N : Integer);
   function Small (N : Integer) return Integer is (N + 1);

   type Callback is access procedure (N : Integer);
   procedure Through (C : Callback; N : Integer) with No_Inline;

   generic
      Step : Integer;
   package Counters is
      procedure Bump (N : Integer) with No_Inline;
   end Counters;

   generic
      type Item is private;
   procedure Swap (A, B : in out Item);

   type Root is tagged record
      V : Integer := 1;
   end record;
   procedure Act (R : in out Root);
   type Child_Kind is new Root with null record;
   overriding procedure Act (R : in out Child_Kind);
   procedure Any (R : in out Root'Class) with No_Inline;
end Figures;
