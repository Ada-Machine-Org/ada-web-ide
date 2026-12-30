--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Unbounded;
with Program_Image;

--  One instruction as text, for the disassembly view, and what the view has to know about it: where it leads, and which
--  registers and addresses it uses.
--
--  It knows all of ARMv6-M (Cortex-M0+), the AVR instructions of the ATmega328P, and RV32I with M, C and Zicsr. The
--  text is that of llvm-objdump 18.1 without the names it adds; test/disasm/check.mjs compares them. Codes that
--  llvm-objdump accepts although the manuals leave them open are accepted here too.
--  References: ARMv6-M Architecture Reference Manual; AVR Instruction Set Manual; The RISC-V Instruction Set Manual,
--  Volumes I and II.
package Decoder with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;
   subtype Word is Program_Image.Word;
   subtype Half is Program_Image.Half;

   --  Onward: to the next one. Skips: AVR's instructions that may leave out the next one. Branches: may go to Target.
   --  Jumps: always does, without a way back. Calls: comes back. Calls_Pointer and Jumps_Pointer: the same, but to
   --  where a register says; also jumps through a table. Ends: returns, or stops the program.
   type Flows is (Onward, Skips, Branches, Jumps, Calls, Calls_Pointer, Jumps_Pointer, Ends);

   subtype Register is Natural range 0 .. 31;
   type Register_Set is array (Register) of Boolean with Pack;

   --  What becomes of register To. Other registers in Written get a value that is not known here.
   --  Constant: Amount. Literal: the word at Target. Sum: From plus Amount. Shift: From, shifted left by Amount.
   --  Sum_Of_Two: From plus Other.
   type Effects is (Nothing, Constant_Value, Literal, Sum, Shift, Sum_Of_Two);

   type Instruction is record
      --  False: no instruction of this processor; Name and Operands are empty.
      Known    : Boolean := False;

      Length   : Positive := 2;                             --  in bytes
      Name     : Unbounded_String;
      Operands : Unbounded_String;
      Flow     : Flows := Onward;

      --  The address in the program's memory that it names itself, for Branches, Jumps, Calls and for data
      Targeted : Boolean := False;
      Target   : Word := 0;

      Written  : Register_Set := [others => False];
      Effect   : Effects := Nothing;
      To, From, Other : Register := 0;
      Amount   : Word := 0;
      Pair     : Boolean := False;                          --  AVR: To and From are pairs of registers

      --  It loads from, stores to or goes to the address in register Base plus Offset. On AVR Base is a pair, and
      --  jumps and calls count in words.
      Based    : Boolean := False;
      Base     : Register := 0;
      Offset   : Word := 0;

      --  AVR: clock cycles, where the manual gives one number, else 0. The Pico reads its code through a cache and the
      --  manual of the ESP32-C3 has no such table, so there is no number for those.
      Cycles   : Natural := 0;
   end record;

   --  Address is where it stands, Second the code after First; it is only looked at if the instruction has four bytes.
   function Decode (Processor : Program_Image.Processors; Address : Word; First, Second : Half) return Instruction;

   --  "0x1f", without leading zeros
   function Hex (W : Word) return String;

end Decoder;
