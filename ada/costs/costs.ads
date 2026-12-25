--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What each subprogram of a linked program costs: stack, instructions, bytes.
--
--  Call "analyse" with the ELF file as bytes and { declared: [{ name, places: [{ file, first, last }], instance }] }:
--  the subprograms of the project by expanded Ada name, with the lines where their declaration and body start.
--  Answer: { subprograms: [...], declared: [...] }, the latter in the order of the question. Subprograms are referred
--  to by index, from 0.
--    subprograms: { name, title, address, size, instructions,
--                   stack: its own frame, on AVR with the return address its caller pushed,
--                   dynamic: the frame also has parts whose size is known only at run time,
--                   calls: [index], total: with the deepest path of calls below it, or null if there is no limit,
--                   atLeast: total is only a lower bound, path: [index] of the deepest path,
--                   why: [{ what, at: index }] for the reasons of null and atLeast,
--                   failing: { total, atLeast, path, why } if they differ once a check fails and the last chance
--                   handler runs }
--    what: "recursion", "data" (frame with dynamic parts), "calls" (through access values or dispatching), "stack"
--    (stack replaced)
--    declared: { own: [index], inlined, into: [index] }
--  Interrupts are not part of any figure. The source position needs debug information (gnat1 -g), all else does not.
package Costs is
   pragma Elaborate_Body;
end Costs;
