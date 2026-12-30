--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;
with Texts;

--  Reads GNAT project files (.gpr) as far as the sources of a crate depend on them: attributes, variables, external
--  values, case, and the packages Naming and Compiler.  Package Sources calls it, first Withs, then Read once the
--  projects named there are read.
--
--  What cannot be known, such as an external value without a default or a variable of another crate's project, has a
--  null value, and so has everything computed from it.  That is no error: it only matters where it is used.
--  The language is described in the chapter "GNAT Project Manager" of the user's guide of GPRbuild.
package Projects is

   --  The text is not a project file. The message is "line 12: ...".
   Error : exception;

   --  Files this project file names in its with clauses, and last the project it extends, as written: relative to the
   --  folder of this file, perhaps without ".gpr"
   function Withs (Text : String) return Texts.Lists.Vector;

   --  What Project_Dir starts with. After it comes a path that counts from the top of the repository, unlike other
   --  relative paths, which count from the folder of the project file they stand in.
   Root : constant String := "/./";

   --  Folder: where the project file is in the repository, without "/" at the end; "" at the top. Only the value of
   --  Project_Dir depends on it.
   --  Known: the projects read so far, by name in lower case; the new one is added.
   --  Externals: { NAME: value }, what external ("NAME") gives.
   --  The answer is { name, kind, extends, folder, variables: { name: value }, attributes: { name: value },
   --    packages: { name: { variables, attributes } }, unknown_case }:
   --    names         in lower case; an attribute with an index is called name(index), with the index in lower case too
   --    value         a string, an array of strings, or null if it is not known
   --    kind          what stands before "project", such as "library" or "aggregate library"; "" if nothing does
   --    extends       the file as written, "" if there is none
   --    folder        the value of Project_Dir: Root and Folder, with "/" at the end
   --    unknown_case  only there, in the project or in a package, if a case depends on a value that is not known: the
   --                  line of the last such case. None of its branches was taken.
   function Read (Text, Folder : String; Known, Externals : JSON.Value) return JSON.Value;

end Projects;
