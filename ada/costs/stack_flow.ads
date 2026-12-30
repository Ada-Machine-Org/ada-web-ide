--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with Program_Image;

--  Follows the instructions of one subprogram, and with them the stack pointer, along every path.
--
--  The stack pointer is known relative to its value on entry, because the instructions that change it are decoded:
--  push, pop, calls, and arithmetic with constants, also by way of registers. Where the value comes from data, the
--  frame is marked as dynamic. A jump to another subprogram is followed like any other, so it costs no more than it
--  does on the chip.
--
--  Costs calls it for each subprogram of the program in Program_Image and adds up the calls. All depths are in bytes
--  and count from the stack pointer on entry; on AVR the return address is on the stack by then and is not included.
--  References: ARMv6-M Architecture Reference Manual; AVR Instruction Set Manual; The RISC-V Instruction Set Manual,
--  Volume I (RV32I, M, C, Zicsr); RISC-V ABIs Specification.
package Stack_Flow with SPARK_Mode => Off is

   --  A call, or a jump to the start of another subprogram. Each instruction is there once for each target.
   type Call is record
      --  The instruction
      From   : Program_Image.Word := 0;

      Target : Program_Image.Word := 0;

      --  False: the address comes from data
      Known  : Boolean := False;

      --  Of the caller's stack at this place; for a call on AVR with the return address it pushes
      Depth  : Natural := 0;

      --  Goes there for good; its depth is part of Followed already
      Jump   : Boolean := False;
   end record;
   package Call_Vectors is new Ada.Containers.Vectors (Positive, Call);

   type Result is record
      --  Deepest point within the subprogram itself
      Frame    : Natural := 0;

      --  Frame, but with what the subprogram jumps to and, on AVR, with the return addresses its calls push. What the
      --  called subprograms use is in neither Frame nor Followed.
      Followed : Natural := 0;

      --  Parts of the frame depend on data
      Dynamic  : Boolean := False;

      --  The same in what it jumps to
      Dynamic_Later : Boolean := False;

      --  The stack pointer is set to something else: a change of tasks, or not understood
      Replaced : Boolean := False;

      Strange  : Boolean := False;                          --  an instruction that is not known here (RISC-V)
      Calls    : Call_Vectors.Vector;
   end record;

   --  Of a subprogram in Program_Image.Subprograms
   function Follow (Index : Natural) return Result;

   --  How many the subprogram has from its first to its last byte, without data between them
   function Instructions (Index : Natural) return Natural;

end Stack_Flow;
