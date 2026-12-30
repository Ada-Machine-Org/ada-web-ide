--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  Needs a runtime with tasks.
package Turns is
   pragma Elaborate_Body;
   protected Guard is
      procedure Set (N : Integer);
      function Get return Integer;
      entry Wait (N : out Integer);
   private
      Value : Integer := 0;
      Ready : Boolean := False;
   end Guard;

   task Worker with Storage_Size => 1024;
end Turns;
