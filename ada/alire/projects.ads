--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Reads GNAT project files (.gpr) as far as the sources of a crate depend on them: attributes, variables, external
--  values, case, and the packages Naming and Compiler. What cannot be known has a null value; it only matters where
--  it is used.

with JSON;
with Texts;

package Projects is

   Error : exception;                           --  "line 12: ..."

   --  Files this project file names in its with clauses, and the project it extends, as written
   function Withs (Text : String) return Texts.Lists.Vector;

   --  What Project_Dir starts with; the path in the repository follows
   Root : constant String := "/./";

   --  Folder: where the project file is in the repository.
   --  Known: the projects read so far, by name in lower case; the new one is added.
   --  Externals: { NAME: value }.
   --  The project is { name, kind, extends, folder, variables: { name: value }, attributes: { name: value },
   --    packages: { name: { variables, attributes } } }; an attribute with an index is called name(index).
   function Read (Text, Folder : String; Known, Externals : JSON.Value) return JSON.Value;

end Projects;
