pragma Ada_2012;

--  ESP32-C3: LED on GPIO8. Time comes from its tasking runtime.
with Machine.Tasking.Delays;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   package Delays renames Machine.Tasking.Delays;
end Board;
