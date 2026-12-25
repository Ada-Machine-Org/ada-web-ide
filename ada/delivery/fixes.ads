--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Which Ada Machine a project is built with. The patch is Apache-2.0 WITH LLVM-exception, like the file it changes.

package Fixes is

   Repository : constant String := "https://github.com/Ada-Machine-Org/ada-machine";
   Commit     : constant String := "b2f28cf3b0eee836dd77eeeba57157b175a214ea";
   Folder     : constant String := "ada-machine/ada-machine-spikes/";
   Range_Own  : constant String := "~0.1.0-dev";      --  the crates' own version; see Manifests

   LF : constant Character := ASCII.LF;
   --  experiments/native-compiler/rp2040-gpio-reset.patch: without it no LED blinks on a real Pico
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

end Fixes;
