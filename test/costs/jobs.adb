--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with Ada.Real_Time;

package body Jobs is
   use Ada.Real_Time;

   procedure Wait is
      T : constant Time := Clock + Milliseconds (Counter mod 7 + 1);
   begin
      delay until T;
      Counter := (Counter + 1) mod 1000;
   end Wait;

   --  1200 bytes of variables
   procedure Deep (N : Integer) with No_Inline;
   procedure Deep (N : Integer) is
      A : array (1 .. 300) of Integer with Volatile;
   begin
      for I in A'Range loop
         A (I) := N;
      end loop;
      Wait;
      Counter := A (N);
   end Deep;

   function Down (N : Integer) return Integer with No_Inline;
   function Down (N : Integer) return Integer is
   begin
      return (if N <= 0 then Counter else Down (N - 1) * Counter + Down (N - 2));
   end Down;

   task body Bare is
   begin
      loop
         Deep (7);
      end loop;
   end Bare;

   task body Counted is
   begin
      loop
         Deep (8);
      end loop;
   end Counted;

   task body Short is
   begin
      loop
         Wait;
         exit when Counter = 1001;                    --  never, or this task would overwrite the others
      end loop;
      Deep (9);
   end Short;

   task body Endless is
   begin
      loop
         Wait;
         Counter := Down (3) mod 1000;
      end loop;
   end Endless;

   task body Plain is
   begin
      loop
         Wait;
      end loop;
   end Plain;

   task body Tiny is
   begin
      loop
         Wait;
         Counter := N;
      end loop;
   end Tiny;

   task body Sized is
   begin
      loop
         Wait;
         Counter := Room;
      end loop;
   end Sized;

   package body Shops is
      task body Clerk is
      begin
         loop
            Wait;
         end loop;
      end Clerk;
   end Shops;
   package Shop is new Shops;                         --  here, because the body of Shops has to come first
end Jobs;
