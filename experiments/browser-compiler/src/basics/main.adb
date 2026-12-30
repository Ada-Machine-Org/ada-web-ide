--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--  Blinks if Float arithmetic, the heap and Atomic objects give the right results.
with Ada.Unchecked_Deallocation;
with Board;

procedure Main is
   type Node;
   type Link is access Node;
   type Node is record
      Value : Integer;
      Next  : Link;
   end record;
   procedure Free is new Ada.Unchecked_Deallocation (Node, Link);

   X    : Float := 1.5 with Volatile;
   Y    : Float := 0.0 with Volatile;
   I    : Integer := 0 with Volatile;
   Flag : Boolean := False with Atomic;
   N    : Integer := 0 with Atomic;
   List : Link;
   Sum  : Integer := 0;
begin
   Board.Setup;
   Y := (X + 1.0) * 2.0 / 4.0 - 0.25;
   I := Integer (Y * 100.0);
   for K in 1 .. 5 loop
      List := new Node'(Value => K, Next => List);
      N := N + 1;
   end loop;
   while List /= null loop
      declare
         First : Link := List;
      begin
         Sum := Sum + First.Value;
         List := First.Next;
         Free (First);
      end;
   end loop;
   Flag := not Flag;
   if I = 100 and then Y < 1.1 and then Float (I) = 100.0 and then Sum = 15 and then N = 5 and then Flag then
      loop
         Board.Set_LED (True);
         Board.Delays.Delay_Ms (250);
         Board.Set_LED (False);
         Board.Delays.Delay_Ms (250);
      end loop;
   end if;
end Main;
