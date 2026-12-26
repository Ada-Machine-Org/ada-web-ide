--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
--  Tasks with stacks of all kinds. Needs a runtime with tasks.
package Jobs is
   Counter : Integer := 0 with Volatile;

   task Bare;                                         --  the runtime's default
   task Counted with Storage_Size => 3 * 512;
   task Short with Storage_Size => 1024;              --  too small for what it calls
   task Endless with Storage_Size => 2048;            --  calls itself

   task type Plain with Storage_Size => 700;          --  no multiple of 8
   type Row is array (1 .. 3) of Plain;
   C : Row;
   task type Tiny (N : Integer) with Storage_Size => 100;      --  less than the runtime allows
   type Pair is record
      One : Plain;
      Two : Tiny (3);
   end record;
   D : Pair;
   task type Sized (Room : Integer) with Storage_Size => Room;
   A : Sized (900);                                   --  known only when the program runs

   generic
   package Shops is
      task Clerk with Storage_Size => 800;
   end Shops;
end Jobs;
