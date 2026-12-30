pragma Ada_2012;

--  Raspberry Pi Pico: LED on GP25.
with Machine.Blocking.Delays, Machine.Generic_Clock;
with RP2040.Clock;

package Board
  with SPARK_Mode
is

   procedure Setup;
   procedure Set_LED (On : Boolean);

   package Clock_Sig is new Machine.Generic_Clock
     (Ticks            => RP2040.Clock.Ticks,
      Ticks_Per_Second => RP2040.Clock.Ticks_Per_Second,
      Now              => RP2040.Clock.Now);
   package Delays is new Machine.Blocking.Delays (Clock => Clock_Sig);
end Board;
