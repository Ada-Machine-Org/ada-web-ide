--  SPDX-License-Identifier: AGPL-3.0-or-later

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Program_Image;

--  What the debug information (DWARF 2 to 4, as GNAT-LLVM writes it) says about subprograms: where each is in the
--  source, and which ones were merged into others. Units in another version are passed over.
--  Costs uses it to find the declarations of the project in the program. The format is described in "DWARF Debugging
--  Information Format", version 4 (dwarfstd.org).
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

   Entities : Entity_Vectors.Vector;
   Copies   : Copy_Vectors.Vector;

   procedure Load;                                          --  from the file in Program_Image
   --  Fills Entities and Copies. Both stay empty if there is no debug information or if it has a form of data that is
   --  not known here.

   procedure Unload;
   --  Empties both

end Debug_Lines;
