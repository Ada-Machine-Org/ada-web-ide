--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

with ESP32C3_PAC.SYSTIMER; use ESP32C3_PAC.SYSTIMER;
with Interfaces; use Interfaces;

package body ESP32C3.Clock
  with SPARK_Mode => Off
is
   function Now return Ticks is
      Op, Hi, Lo : Unsigned_32;
   begin
      --  The timer copies its count when asked to, and says when the copy is complete.
      UNIT0_OP := UNIT0_OP_UPDATE;
      loop
         Op := UNIT0_OP;
         exit when (Op and UNIT0_OP_VALUE_VALID) /= 0;
      end loop;
      Hi := UNIT0_VALUE_HI;
      Lo := UNIT0_VALUE_LO;
      return Ticks (Shift_Left (Unsigned_64 (Hi and 16#F_FFFF#), 32) or Unsigned_64 (Lo));
   end Now;
end ESP32C3.Clock;
