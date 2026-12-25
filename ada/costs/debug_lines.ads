--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What the debug information (DWARF 2 to 4, as GNAT-LLVM writes it) says about subprograms: where each is in the
--  source, and which ones were merged into others. Units in another version are passed over.

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Program_Image;

package Debug_Lines with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;

   type Entity is record
      Name      : Unbounded_String;                         --  expanded, as in the symbol table
      File      : Unbounded_String;                         --  with its folder
      Line      : Natural := 0;
      Placed    : Boolean := False;                         --  it has code of its own, at Address
      Address   : Program_Image.Word := 0;
      Inlined   : Boolean := False;                         --  copies of it are inside others
   end record;
   package Entity_Vectors is new Ada.Containers.Vectors (Positive, Entity);

   type Copy is record
      What : Positive;                                      --  index in Entities
      Into : Program_Image.Word;                                   --  address of the subprogram that holds it
   end record;
   package Copy_Vectors is new Ada.Containers.Vectors (Positive, Copy);

   Entities : Entity_Vectors.Vector;
   Copies   : Copy_Vectors.Vector;

   procedure Load;                                          --  from the file in Program_Image
   procedure Unload;

end Debug_Lines;
