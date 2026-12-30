--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Which Ada Machine a project is built with. The patches are Apache-2.0 WITH LLVM-exception, like the files they
--  change. Scripts writes these constants into ada-machine.sh, which fetches that commit and applies the patch;
--  Manifests refers to the crates in the fetched folder.
package Fixes is

   Repository : constant String := "https://github.com/Ada-Machine-Org/ada-machine";

   --  The commit that the library of the IDE was made from; test/delivery.test.mjs compares them.
   Commit     : constant String := "b2f28cf3b0eee836dd77eeeba57157b175a214ea";

   --  Where the crates of that commit are after ada-machine.sh has fetched them, from the folder of the project
   Folder     : constant String := "ada-machine/ada-machine-spikes/";

   --  To be raised with every change to the patches, so that ada-machine.sh fetches and patches the crates again
   Revision   : constant String := "2";

   Range_Own  : constant String := "~0.1.0-dev";      --  the crates' own version; see Manifests

   LF : constant Character := ASCII.LF;

   --  experiments/native-compiler/rp2040-gpio-reset.patch: without it no LED blinks on a real Pico.
   --  The text has to stay the same as that file; test/delivery.test.mjs compares them.
   GPIO_Reset : constant String :=
     "diff --git a/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.adb b/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.adb" & LF &
     "index a10471d..6e1203e 100644" & LF &
     "--- a/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.adb" & LF &
     "+++ b/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.adb" & LF &
     "@@ -1,4 +1,5 @@" & LF &
     " with RP2040_PAC.SIO;        use RP2040_PAC.SIO;" & LF &
     "+with RP2040_PAC.Resets;     use RP2040_PAC.Resets;" & LF &
     " with RP2040_PAC.IO_Bank0;   use RP2040_PAC.IO_Bank0;" & LF &
     " with RP2040_PAC.Pads_Bank0; use RP2040_PAC.Pads_Bank0;" & LF &
     " with Interfaces; use Interfaces;" & LF &
     "@@ -23,7 +24,21 @@ is" & LF &
     "       A : constant RP2040_PAC.Pads_Bank0.Pin_Index :=" & LF &
     "         RP2040_PAC.Pads_Bank0.Pin_Index (Pin);" & LF &
     "       Pad : Unsigned_32 := PAD_IE or PAD_SCHMITT;   --  input path always on" & LF &
     "+      Wanted    : constant Unsigned_32 := RESET_IO_BANK0 or RESET_PADS_BANK0;" & LF &
     "+      Reset_Now : Unsigned_32;" & LF &
     "+      Done_Now  : Unsigned_32;" & LF &
     "    begin" & LF &
     "+      --  Bring IO_BANK0 and PADS_BANK0 out of reset (idempotent), same" & LF &
     "+      --  sequence as RP2040.UART0.Enable. The chip holds them in reset" & LF &
     "+      --  after power-up and neither the boot ROM nor the runtime releases" & LF &
     "+      --  IO_BANK0: without this the writes below have no effect." & LF &
     "+      Reset_Now := RESET;" & LF &
     "+      RESET     := Reset_Now and not Wanted;" & LF &
     "+      loop" & LF &
     "+         Done_Now := RESET_DONE;" & LF &
     "+         exit when (Done_Now and Wanted) = Wanted;" & LF &
     "+      end loop;" & LF &
     "+" & LF &
     "       case P is" & LF &
     "          when Floating  => null;" & LF &
     "          when Pull_Up   => Pad := Pad or PAD_PUE;" & LF &
     "diff --git a/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.ads b/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.ads" & LF &
     "index ac8dda0..79ba31d 100644" & LF &
     "--- a/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.ads" & LF &
     "+++ b/ada-machine-spikes/rp2040_hal/src/rp2040-gpio.ads" & LF &
     "@@ -2,6 +2,7 @@" & LF &
     " --  doc), with Global contracts added naming the backing PAC registers" & LF &
     " --  (an addition beyond the literal " & Character'Val (16#C2#) & Character'Val (16#A7#) & "6.4 excerpt, in the spirit of " & Character'Val (16#C2#) & Character'Val (16#A7#) & "6.6)." & LF &
     " with RP2040_PAC.SIO, RP2040_PAC.IO_Bank0, RP2040_PAC.Pads_Bank0;" & LF &
     "+with RP2040_PAC.Resets;" & LF &
     " " & LF &
     " package RP2040.GPIO" & LF &
     "   with Preelaborate, SPARK_Mode" & LF &
     "@@ -17,7 +18,9 @@ is" & LF &
     "    --  Output's ""the whole object is (re)written"" claim would overclaim" & LF &
     "    --  (same lesson as ESP32C3.SPI2/GPIO's own Global aspects)." & LF &
     "    procedure Configure (Pin : Pin_Id; Dir : Direction; P : Pull := Floating)" & LF &
     "-     with Global => (In_Out => (RP2040_PAC.Pads_Bank0.Pads," & LF &
     "+     with Global => (Input  => RP2040_PAC.Resets.RESET_DONE," & LF &
     "+                     In_Out => (RP2040_PAC.Resets.RESET," & LF &
     "+                                RP2040_PAC.Pads_Bank0.Pads," & LF &
     "                                 RP2040_PAC.IO_Bank0.Pins," & LF &
     "                                 RP2040_PAC.SIO.GPIO_OE_SET," & LF &
     "                                 RP2040_PAC.SIO.GPIO_OE_CLR));" & LF;

   --  experiments/native-compiler/atmega328p-delays.patch: without it delays on the Uno are 4.75 times too long
   Delays : constant String :=
     "diff --git a/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.adb b/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.adb" & LF &
     "index 7b31ecb..5ea03af 100644" & LF &
     "--- a/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.adb" & LF &
     "+++ b/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.adb" & LF &
     "@@ -8,44 +8,69 @@ package body ATmega328P.Delays" & LF &
     " is" & LF &
     " " & LF &
     "    --  No timer used (" & Character'Val (16#C2#) & Character'Val (16#A7#) & "10.1: AVR ZFP owns no tick -- a tick would" & LF &
     "-   --  confiscate one of the application's few timers). A NOP-count busy" & LF &
     "-   --  loop, calibrated by F_CPU, mirrors avr-libc's util/delay.h -- an" & LF &
     "-   --  approximation (4 cycles/iteration is typical for a decrement-and-" & LF &
     "-   --  branch loop on classic AVR at -O1+), not a cycle-exact clock." & LF &
     "+   --  confiscate one of the application's few timers). A busy loop" & LF &
     "+   --  calibrated by F_CPU, like avr-libc's util/delay.h." & LF &
     "+   --" & LF &
     "+   --  The loop is inline assembler, so its length does not depend on the" & LF &
     "+   --  compiler or the optimisation level: SBIW (2 cycles) plus a taken" & LF &
     "+   --  BRNE (2 cycles) is exactly 4 cycles per pass. (A Volatile Ada" & LF &
     "+   --  counter, as before, took 18-19 cycles per pass instead of the 4" & LF &
     "+   --  assumed, so every delay was about 4.5 times too long.)" & LF &
     "    Cycles_Per_Loop : constant := 4;" & LF &
     " " & LF &
     "+   --  Delay_Us waits in steps of at most 1 ms, so every count fits Spin's" & LF &
     "+   --  16-bit counter; computing the whole delay at once overflowed AVR's" & LF &
     "+   --  16-bit Integer above 8191 us at 16 MHz and returned almost at once." & LF &
     "+   Cycles_Per_Ms : constant := ATmega328P_HAL_Config.F_CPU / 1_000;" & LF &
     "+   Loops_Per_Ms  : constant :=" & LF &
     "+     (Cycles_Per_Ms + Cycles_Per_Loop - 1) / Cycles_Per_Loop;" & LF &
     "+   pragma Compile_Time_Error" & LF &
     "+     (Loops_Per_Ms > 65_535, ""F_CPU too high for a 16-bit 1 ms spin count"");" & LF &
     "+" & LF &
     "    --  Declared separately from its body: Spin is called from Delay_Us," & LF &
     "    --  which stays in SPARK, and SPARK code may only call a SPARK_Mode" & LF &
     "-   --  Off subprogram if that subprogram has its own SPARK-visible" & LF &
     "-   --  declaration (its body's SPARK_Mode Off is then a body-only" & LF &
     "-   --  matter). Count needs to be Volatile (else an optimizing compiler" & LF &
     "-   --  could prove the countdown's final value is unused and delete the" & LF &
     "-   --  whole loop) -- SPARK requires effectively volatile objects to be" & LF &
     "-   --  at library level, not local to a subprogram, so the body can't" & LF &
     "-   --  stay in SPARK, same as Sleep_Idle below for its own reason." & LF &
     "-   procedure Spin (Iterations : Natural);" & LF &
     "-" & LF &
     "-   procedure Spin (Iterations : Natural)" & LF &
     "+   --  Off subprogram that has its own SPARK-visible declaration. The body" & LF &
     "+   --  is inline assembler, outside the SPARK subset." & LF &
     "+   --  Inline_Always (also on Delay_Us/Delay_Ms in the spec): the host" & LF &
     "+   --  stand-in build of this crate never calls them, so no out-of-line" & LF &
     "+   --  copy is emitted there and the host compiler never sees the AVR-only" & LF &
     "+   --  ""w"" register constraint -- same trick as Sleep_Idle." & LF &
     "+   procedure Spin (Count : Unsigned_16)" & LF &
     "+     with Inline_Always, Global => null;" & LF &
     "+" & LF &
     "+   procedure Spin (Count : Unsigned_16)" & LF &
     "      with SPARK_Mode => Off" & LF &
     "    is" & LF &
     "-      Count : Natural := Iterations with Volatile;" & LF &
     "+      C : Unsigned_16 := Count;" & LF &
     "    begin" & LF &
     "-      while Count > 0 loop" & LF &
     "-         Count := Count - 1;" & LF &
     "-      end loop;" & LF &
     "+      if C /= 0 then                --  a count of 0 would run 65_536 passes" & LF &
     "+         Asm (""1: sbiw %0, 1"" & ASCII.LF & ASCII.HT & ""brne 1b""," & LF &
     "+              Outputs  => Unsigned_16'Asm_Output (""=w"", C)," & LF &
     "+              Inputs   => Unsigned_16'Asm_Input (""0"", C)," & LF &
     "+              Volatile => True);" & LF &
     "+      end if;" & LF &
     "    end Spin;" & LF &
     " " & LF &
     "    procedure Delay_Us (Us : Natural) is" & LF &
     "-      Cycles : constant Long_Long_Integer :=" & LF &
     "-        Long_Long_Integer (Us) * ATmega328P_HAL_Config.F_CPU / 1_000_000;" & LF &
     "+      Whole_Ms : Natural := Us / 1_000;" & LF &
     "+      Rest_Us  : constant Natural := Us mod 1_000;       --  0 .. 999" & LF &
     "+      --  Rounded up, so the wait is never shorter than asked for; at most" & LF &
     "+      --  999 * Cycles_Per_Ms, which fits 32 bits up to about 4 GHz." & LF &
     "+      Rest_Cycles : constant Unsigned_32 :=" & LF &
     "+        (Unsigned_32 (Rest_Us) * Cycles_Per_Ms + 999) / 1_000;" & LF &
     "    begin" & LF &
     "-      Spin (Natural (Cycles / Cycles_Per_Loop));" & LF &
     "+      while Whole_Ms > 0 loop" & LF &
     "+         Spin (Loops_Per_Ms);" & LF &
     "+         Whole_Ms := Whole_Ms - 1;" & LF &
     "+      end loop;" & LF &
     "+      Spin (Unsigned_16 ((Rest_Cycles + Cycles_Per_Loop - 1)" & LF &
     "+                         / Cycles_Per_Loop));" & LF &
     "    end Delay_Us;" & LF &
     " " & LF &
     "    procedure Delay_Ms (Ms : Natural) is" & LF &
     "    begin" & LF &
     "       for I in 1 .. Ms loop" & LF &
     "-         Delay_Us (1_000);" & LF &
     "+         Spin (Loops_Per_Ms);" & LF &
     "       end loop;" & LF &
     "    end Delay_Ms;" & LF &
     " " & LF &
     "diff --git a/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.ads b/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.ads" & LF &
     "index be10f8f..46dd241 100644" & LF &
     "--- a/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.ads" & LF &
     "+++ b/ada-machine-spikes/atmega328p_hal/src/atmega328p-delays.ads" & LF &
     "@@ -6,10 +6,14 @@ with ATmega328P_PAC.Sleep;" & LF &
     " package ATmega328P.Delays" & LF &
     "   with Preelaborate, SPARK_Mode" & LF &
     " is" & LF &
     "+   --  Inline_Always: see Spin in the body (keeps the AVR-only inline" & LF &
     "+   --  assembler out of the host stand-in build, which never calls these)." & LF &
     "    procedure Delay_Us (Us : Natural)" & LF &
     "-     with Global => null;      --  a pure busy-loop on a local counter" & LF &
     "+     with Inline_Always," & LF &
     "+          Global => null;      --  a pure busy-loop on a register counter" & LF &
     "    procedure Delay_Ms (Ms : Natural)" & LF &
     "-     with Global => null;" & LF &
     "+     with Inline_Always," & LF &
     "+          Global => null;" & LF &
     "    procedure Sleep_Idle" & LF &
     "      with Inline_Always,       --  SLEEP (idle); wakes on any IRQ" & LF &
     "           Global => (In_Out => ATmega328P_PAC.Sleep.SMCR);" & LF;

   --  experiments/native-compiler/bme280-pressure.patch: without it the Uno computes wrong air pressures
   Pressure : constant String :=
     "diff --git a/ada-machine-spikes/bme280/src/bme280.adb b/ada-machine-spikes/bme280/src/bme280.adb" & LF &
     "index 4c28e28..7406c62 100644" & LF &
     "--- a/ada-machine-spikes/bme280/src/bme280.adb" & LF &
     "+++ b/ada-machine-spikes/bme280/src/bme280.adb" & LF &
     "@@ -113,7 +113,6 @@ is" & LF &
     "    --  'Base, not the subtype: Hectopascal's own range (300.00 .. 1100.00)" & LF &
     "    --  does not include the 0.01 unit value itself." & LF &
     "    One_Cent : constant Celsius'Base     := 0.01;" & LF &
     "-   One_Pa   : constant Hectopascal'Base := 0.01;" & LF &
     "    One_RH   : constant Percent_RH'Base  := 0.01;" & LF &
     " " & LF &
     "    --  Operations -----------------------------------------------------" & LF &
     "@@ -321,7 +320,8 @@ is" & LF &
     "       H_Cent  := Clamp ((ASR (VH, 12) * 100 + 512) / 1_024, 0, 10_000);" & LF &
     " " & LF &
     "       Result.Temperature := Celsius     (One_Cent * Integer (T_Cents));" & LF &
     "-      Result.Pressure    := Hectopascal (One_Pa   * Integer (P_Pa));" & LF &
     "+      --  Integer has 16 bits on AVR, too few for a pressure in Pa." & LF &
     "+      Result.Pressure    := Hectopascal (Hectopascal'Base (P_Pa) / 100);" & LF &
     "       Result.Humidity    := Percent_RH  (One_RH   * Integer (H_Cent));" & LF &
     "    end Measure;" & LF &
     " " & LF;

   --  The files of data/crates/esp32c3_hal: the clock that ada-machine's esp32c3_hal lacks
   ESP_Clock : constant String :=
     "diff --git a/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.adb b/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.adb" & LF &
     "new file mode 100644" & LF &
     "--- /dev/null" & LF &
     "+++ b/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.adb" & LF &
     "@@ -0,0 +1,21 @@" & LF &
     "+--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception" & LF &
     "+with ESP32C3_PAC.SYSTIMER; use ESP32C3_PAC.SYSTIMER;" & LF &
     "+with Interfaces; use Interfaces;" & LF &
     "+" & LF &
     "+package body ESP32C3.Clock" & LF &
     "+  with SPARK_Mode => Off" & LF &
     "+is" & LF &
     "+   function Now return Ticks is" & LF &
     "+      Op, Hi, Lo : Unsigned_32;" & LF &
     "+   begin" & LF &
     "+      --  The timer copies its count when asked to, and says when the copy is complete." & LF &
     "+      UNIT0_OP := UNIT0_OP_UPDATE;" & LF &
     "+      loop" & LF &
     "+         Op := UNIT0_OP;" & LF &
     "+         exit when (Op and UNIT0_OP_VALUE_VALID) /= 0;" & LF &
     "+      end loop;" & LF &
     "+      Hi := UNIT0_VALUE_HI;" & LF &
     "+      Lo := UNIT0_VALUE_LO;" & LF &
     "+      return Ticks (Shift_Left (Unsigned_64 (Hi and 16#F_FFFF#), 32) or Unsigned_64 (Lo));" & LF &
     "+   end Now;" & LF &
     "+end ESP32C3.Clock;" & LF &
     "diff --git a/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.ads b/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.ads" & LF &
     "new file mode 100644" & LF &
     "--- /dev/null" & LF &
     "+++ b/ada-machine-spikes/esp32c3_hal/src/esp32c3-clock.ads" & LF &
     "@@ -0,0 +1,19 @@" & LF &
     "+--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception" & LF &
     "+--" & LF &
     "+--  Reads the system timer, which runs from reset on and is left as it is." & LF &
     "+--  An addition to ada-machine's esp32c3_hal, which has no clock of its own." & LF &
     "+with ESP32C3_PAC.SYSTIMER;" & LF &
     "+" & LF &
     "+package ESP32C3.Clock" & LF &
     "+  with Preelaborate, SPARK_Mode" & LF &
     "+is" & LF &
     "+   type Ticks is mod 2**52;" & LF &
     "+   Ticks_Per_Second : constant := 16_000_000;" & LF &
     "+" & LF &
     "+   --  Reading takes a write to UNIT0_OP, which only copies the count. SPARK has no way to say that of a function," & LF &
     "+   --  so the body is outside of it." & LF &
     "+   function Now return Ticks" & LF &
     "+     with Volatile_Function," & LF &
     "+          Global => (Input => (ESP32C3_PAC.SYSTIMER.UNIT0_OP, ESP32C3_PAC.SYSTIMER.UNIT0_VALUE_HI," & LF &
     "+                               ESP32C3_PAC.SYSTIMER.UNIT0_VALUE_LO));" & LF &
     "+end ESP32C3.Clock;" & LF &
     "diff --git a/ada-machine-spikes/esp32c3_pac/src/esp32c3_pac-systimer.ads b/ada-machine-spikes/esp32c3_pac/src/esp32c3_pac-systimer.ads" & LF &
     "new file mode 100644" & LF &
     "--- /dev/null" & LF &
     "+++ b/ada-machine-spikes/esp32c3_pac/src/esp32c3_pac-systimer.ads" & LF &
     "@@ -0,0 +1,24 @@" & LF &
     "+--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception" & LF &
     "+--" & LF &
     "+--  ESP32-C3 system timer, base 16#6002_3000#: unit 0, as far as reading the time needs it." & LF &
     "+--  It counts at 16 MHz from reset on, whatever the processor's clock is" & LF &
     "+--  (ESP32-C3 Technical Reference Manual, chapter ""System Timer"")." & LF &
     "+with System;" & LF &
     "+with System.Storage_Elements; use System.Storage_Elements;" & LF &
     "+with Interfaces; use Interfaces;" & LF &
     "+" & LF &
     "+package ESP32C3_PAC.SYSTIMER" & LF &
     "+  with Preelaborate, SPARK_Mode" & LF &
     "+is" & LF &
     "+   Base : constant System.Address := System'To_Address (16#6002_3000#);" & LF &
     "+" & LF &
     "+   UNIT0_OP : Unsigned_32" & LF &
     "+     with Volatile, Async_Readers, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#04#;" & LF &
     "+   UNIT0_OP_VALUE_VALID : constant := 2**29;" & LF &
     "+   UNIT0_OP_UPDATE      : constant := 2**30;" & LF &
     "+" & LF &
     "+   UNIT0_VALUE_HI : Unsigned_32" & LF &
     "+     with Volatile, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#40#;" & LF &
     "+   UNIT0_VALUE_LO : Unsigned_32" & LF &
     "+     with Volatile, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#44#;" & LF &
     "+end ESP32C3_PAC.SYSTIMER;" & LF;

end Fixes;
