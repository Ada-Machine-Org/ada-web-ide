pragma Ada_2012;

with Ada.Real_Time;

package body Heartbeat is
   use type Ada.Real_Time.Time;

   protected Elapsed is
      procedure Advance;
      function Value return Second;
   private
      Count : Second := 0;
   end Elapsed;

   protected body Elapsed is
      procedure Advance is
      begin
         Count := Count + 1;
      end Advance;

      function Value return Second is (Count);
   end Elapsed;

   function Now return Second is (Elapsed.Value);

   task body Counter is
      Wake_Up : Ada.Real_Time.Time := Ada.Real_Time.Clock;
   begin
      loop
         Wake_Up := Wake_Up + Ada.Real_Time.Seconds (1);
         delay until Wake_Up;
         Elapsed.Advance;
      end loop;
   end Counter;
end Heartbeat;
