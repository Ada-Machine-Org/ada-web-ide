pragma Ada_2012;

--  Counts seconds in a task of its own.
package Heartbeat is
   type Second is mod 2**16;

   function Now return Second;
   function Is_Even return Boolean is (Now mod 2 = 0);

   task Counter;
end Heartbeat;
