--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with Figures;

package body Shapes is
   use Figures;
   type Block is array (Positive range <>) of Integer with Volatile_Components;
   type Handler is access procedure (N : Integer);
   Next : Handler := Leaf'Access with Volatile;

   procedure Choose (N : Integer) is
   begin
      case N is
         when 0      => Add (N);
         when 1      => Add (N, 7);
         when 2      => Large (N);
         when 3      => Leaf (N + 1);
         when 4      => Sink := Sink / 3;
         when 5      => Page (N);
         when 6      => Sink := Sink * 5;
         when 7      => Sink := 0;
         when others => null;
      end case;
      Sink := Sink mod 1000;
   end Choose;

   procedure Page (N : Integer) is
      B : Block (1 .. 1000);
   begin
      for I in B'Range loop
         B (I) := N;
      end loop;
      Leaf (B (N + 1));
      Sink := B (N + 1);
   end Page;

   procedure Lined_Up (N : Integer) is
      B : Block (1 .. 16) with Alignment => 64;
   begin
      for I in B'Range loop
         B (I) := N;
      end loop;
      Leaf (B (3));
      Sink := B (2);
   end Lined_Up;

   procedure Last (N : Integer) is
   begin
      Sink := N;
      Large (N);
   end Last;

   procedure Hand_Over (N : Integer) is
   begin
      Sink := N;
      Next (N);
   end Hand_Over;

   function Ratio (A, B : Float) return Float is (A / B);
   function Ratio (A, B : Long_Float) return Long_Float is (A / B + A * B);
   function Ratio (A, B : Long_Long_Integer) return Long_Long_Integer is (A / B + A mod B);

   procedure Say (N : Integer) is
      Text : constant String := "N is" & N'Image;
   begin
      for C of Text loop
         Leaf (Character'Pos (C));
      end loop;
   end Say;

   function Ping (N : Integer) return Integer is (if N = 0 then Sink else Pong (N - 1));
   function Pong (N : Integer) return Integer is (if N = 0 then Sink + 1 else Ping (N - 1));

   procedure All_Of_Them (N : Integer) is
   begin
      for I in 0 .. 8 loop
         Choose (I);
      end loop;
      Lined_Up (N);
      Last (N);
      Hand_Over (N);
      Sink := Integer (Ratio (Float (N), 3.0)) + Integer (Ratio (Long_Float (N), 3.0))
        + Integer (Ratio (Long_Long_Integer (N) * 1_000_000_007, 12_345_678_901) mod 1000);
      Say (N);
      Sink := Ping (N) mod 1000;
   end All_Of_Them;
end Shapes;
