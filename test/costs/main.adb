--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with Board;
with Figures.Child;

procedure Main is
   use Figures;
   R  : Root;
   D  : Figures.Child_Kind;
   On : Boolean := False;
begin
   Board.Setup;
   loop
      Figures.Child.Deep (Sink);
      Add (Count (Sink mod 50));
      Add (Add (Sink));
      Sink := Integer (Count'(Count (Sink mod 90) + On));
      Outer (Small (Sink));
      Sink := Again (6);
      Even (5);
      Sized (Sink mod 20 + 1);
      Through (Leaf'Access, Sink);
      Through (Even'Access, 3);
      Figures.Child.By_Two.Bump (2);
      Figures.Child.By_Three.Bump (3);
      Any (R);
      Any (D);
      On := not On;
      Board.Set_Led (On);
   end loop;
end Main;
