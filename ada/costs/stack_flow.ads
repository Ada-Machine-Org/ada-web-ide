--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Follows the instructions of one subprogram, and with them the stack pointer, along every path.
--
--  The stack pointer is known relative to its value on entry, because the instructions that change it are decoded:
--  push, pop, calls, and arithmetic with constants, also by way of registers. Where the value comes from data, the
--  frame is marked as dynamic. A jump to another subprogram is followed like any other, so it costs no more than it
--  does on the chip.

with Ada.Containers.Vectors;
with Program_Image;

package Stack_Flow with SPARK_Mode => Off is

   type Call is record
      From   : Program_Image.Word := 0;                            --  the instruction
      Target : Program_Image.Word := 0;
      Known  : Boolean := False;                            --  False: the address comes from data
      --  of the caller's stack at this place, with the return address on AVR
      Depth  : Natural := 0;
      --  goes there for good; its depth is part of Followed already
      Jump   : Boolean := False;
   end record;
   package Call_Vectors is new Ada.Containers.Vectors (Positive, Call);

   type Result is record
      Frame    : Natural := 0;                              --  deepest point within the subprogram itself
      Followed : Natural := 0;                              --  the same, including what it jumps to
      Dynamic  : Boolean := False;                          --  parts of the frame depend on data
      Dynamic_Later : Boolean := False;                     --  the same in what it jumps to
      --  the stack pointer is set to something else: a change of tasks, or not understood
      Replaced : Boolean := False;
      Calls    : Call_Vectors.Vector;
   end record;

   function Follow (Index : Natural) return Result;         --  of a subprogram in Program_Image.Subprograms
   function Instructions (Index : Natural) return Natural;

end Stack_Flow;
