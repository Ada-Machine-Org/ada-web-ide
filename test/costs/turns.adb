--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with Figures;

package body Turns is
   protected body Guard is
      procedure Set (N : Integer) is
      begin
         Value := N;
         Ready := True;
         Figures.Leaf (N);
      end Set;

      function Get return Integer is (Value);

      entry Wait (N : out Integer) when Ready is
      begin
         N := Value;
         Ready := False;
      end Wait;
   end Guard;

   task body Worker is
      N : Integer;
   begin
      loop
         Guard.Wait (N);
         Figures.Sink := N + Guard.Get;
      end loop;
   end Worker;
end Turns;
