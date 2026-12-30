--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

--
--  ESP32-C3 system timer, base 16#6002_3000#: unit 0, as far as reading the time needs it.
--  It counts at 16 MHz from reset on, whatever the processor's clock is
--  (ESP32-C3 Technical Reference Manual, chapter "System Timer").
with System;
with System.Storage_Elements; use System.Storage_Elements;
with Interfaces; use Interfaces;

package ESP32C3_PAC.SYSTIMER
  with Preelaborate, SPARK_Mode
is
   Base : constant System.Address := System'To_Address (16#6002_3000#);

   UNIT0_OP : Unsigned_32
     with Volatile, Async_Readers, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#04#;
   UNIT0_OP_VALUE_VALID : constant := 2**29;
   UNIT0_OP_UPDATE      : constant := 2**30;

   UNIT0_VALUE_HI : Unsigned_32
     with Volatile, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#40#;
   UNIT0_VALUE_LO : Unsigned_32
     with Volatile, Async_Writers, Volatile_Full_Access, Size => 32, Address => Base + 16#44#;
end ESP32C3_PAC.SYSTIMER;
