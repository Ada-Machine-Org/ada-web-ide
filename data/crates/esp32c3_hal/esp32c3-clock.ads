--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--
--  Reads the system timer, which runs from reset on and is left as it is.
--  An addition to ada-machine's esp32c3_hal, which has no clock of its own.
with ESP32C3_PAC.SYSTIMER;

package ESP32C3.Clock
  with Preelaborate, SPARK_Mode
is
   type Ticks is mod 2**52;
   Ticks_Per_Second : constant := 16_000_000;

   --  Reading takes a write to UNIT0_OP, which only copies the count. SPARK has no way to say that of a function,
   --  so the body is outside of it.
   function Now return Ticks
     with Volatile_Function,
          Global => (Input => (ESP32C3_PAC.SYSTIMER.UNIT0_OP, ESP32C3_PAC.SYSTIMER.UNIT0_VALUE_HI,
                               ESP32C3_PAC.SYSTIMER.UNIT0_VALUE_LO));
end ESP32C3.Clock;
