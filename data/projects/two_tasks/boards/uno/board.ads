pragma Ada_2012;

--  Arduino Uno: LED on PB5, digital pin 13.
with ATmega328P.Delays;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   --  Calibrated busy-wait, no timer needed.
   package Delays renames ATmega328P.Delays;
end Board;
