--  SPDX-License-Identifier: AGPL-3.0-or-later

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Program_Image;

--  What the debug information (DWARF 2 to 4, as GNAT-LLVM writes it) says about subprograms: where each is in the
--  source, and which ones were merged into others; and about tasks: how large their stacks are. Units in another
--  version are passed over. Costs uses it to find the declarations of the project in the program. The format is
--  described in "DWARF Debugging Information Format", version 4 (dwarfstd.org).
package Debug_Lines with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;

   --  One entry about a subprogram. The same subprogram may have several: one for its declaration, one for its code.
   type Entity is record
      Name      : Unbounded_String;                         --  expanded, as in the symbol table
      File      : Unbounded_String;                         --  with its folder
      Line      : Natural := 0;
      Placed    : Boolean := False;                         --  it has code of its own, at Address
      Address   : Program_Image.Word := 0;                  --  as in the file; for Thumb the lowest bit may be set
      Inlined   : Boolean := False;                         --  copies of it are inside others
   end record;
   package Entity_Vectors is new Ada.Containers.Vectors (Positive, Entity);

   --  What was inlined into Into; each pair once, however many copies there are
   type Copy is record
      What : Positive;                                      --  index in Entities
      Into : Program_Image.Word;                                   --  Address of the subprogram that holds it
   end record;
   package Copy_Vectors is new Ada.Containers.Vectors (Positive, Copy);

   --  A variable that is a task or holds some. A task without a type is such a variable too. The runtimes with tasks of
   --  this IDE keep the stack in the task's own record, where GNAT has made it as large as the runtime will take it to
   --  be: the Storage_Size, at least the runtime's minimum, or its default if none is given.
   type Task_Stack is record
      Name  : Unbounded_String;                             --  as in the symbol table; ".x" for a component x
      File  : Unbounded_String;                             --  where the task or its type is declared
      Line  : Natural := 0;
      Count : Positive := 1;                                --  more in an array
      Size  : Natural := 0;                                 --  of one stack, in bytes
      Address : Program_Image.Word := 0;                    --  where the first one begins
   end record;
   package Stack_Vectors is new Ada.Containers.Vectors (Positive, Task_Stack);

   Entities : Entity_Vectors.Vector;
   Copies   : Copy_Vectors.Vector;

   --  Without tasks whose size is only known at run time, because it depends on a discriminant; GNAT describes those
   --  in no way that could be read here.
   Stacks   : Stack_Vectors.Vector;

   --  Fills Entities, Copies and Stacks from the file in Program_Image. All stay empty if there is no debug information
   --  or if it has a form of data that is not known here.
   procedure Load;

   --  Empties Entities and Copies
   procedure Unload;

end Debug_Lines;
