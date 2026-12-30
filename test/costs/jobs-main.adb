--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with Ada.Real_Time;
with Board;
with Jobs;

procedure Main is
   use Ada.Real_Time;
   T  : Time := Clock;
   On : Boolean := False;
begin
   Board.Setup;
   loop
      Jobs.Counter := Jobs.Counter / 2;
      T := T + Milliseconds (20);
      delay until T;
      On := not On;
      Board.Set_Led (On);
   end loop;
end Main;
