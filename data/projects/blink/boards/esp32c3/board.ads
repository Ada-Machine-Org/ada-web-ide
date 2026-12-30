pragma Ada_2012;

--  ESP32-C3: LED on GPIO8. That is a plain LED on SuperMini boards. Espressif's own
--  DevKits have an addressable RGB LED there, which this does not light.
with Machine.Blocking.Delays, Machine.Generic_Clock;
with ESP32C3.Clock;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   package Clock_Sig is new Machine.Generic_Clock
     (Ticks            => ESP32C3.Clock.Ticks,
      Ticks_Per_Second => ESP32C3.Clock.Ticks_Per_Second,
      Now              => ESP32C3.Clock.Now);
   package Delays is new Machine.Blocking.Delays (Clock => Clock_Sig);
end Board;
