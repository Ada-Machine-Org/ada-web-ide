--  SPDX-License-Identifier: AGPL-3.0-or-later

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
--  References: ARMv6-M Architecture Reference Manual; AVR Instruction Set Manual.
package Stack_Flow with SPARK_Mode => Off is

   --  A call, or a jump to the start of another subprogram. Each instruction is there once for each target.
   type Call is record
      From   : Program_Image.Word := 0;                            --  the instruction
      Target : Program_Image.Word := 0;
      Known  : Boolean := False;                            --  False: the address comes from data
      --  of the caller's stack at this place; for a call on AVR with the return address it pushes
      Depth  : Natural := 0;
      --  goes there for good; its depth is part of Followed already
      Jump   : Boolean := False;
   end record;
   package Call_Vectors is new Ada.Containers.Vectors (Positive, Call);

   type Result is record
      Frame    : Natural := 0;                              --  deepest point within the subprogram itself
      Followed : Natural := 0;                              --  see below
      Dynamic  : Boolean := False;                          --  parts of the frame depend on data
      Dynamic_Later : Boolean := False;                     --  the same in what it jumps to
      --  the stack pointer is set to something else: a change of tasks, or not understood
      Replaced : Boolean := False;
      Calls    : Call_Vectors.Vector;
   end record;
   --  Followed is Frame, but with what the subprogram jumps to and, on AVR, with the return addresses its calls push.
   --  What the called subprograms use is in neither.

   function Follow (Index : Natural) return Result;         --  of a subprogram in Program_Image.Subprograms
   function Instructions (Index : Natural) return Natural;
   --  How many the subprogram has from its first to its last byte, without data between them

end Stack_Flow;
