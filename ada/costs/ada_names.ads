--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  From the names in the symbol table of a program back to those in the source. Costs and Listings use it.
--
--  "Name" is as in the symbol table. All functions take any text; a name that did not come from Ada stays as it is, up
--  to capitals.
package Ada_Names is

   --  Without what GNAT and LLVM append to tell equal names apart
   function Plain (Name : String) return String;

   --  Without the names of blocks, and without the mark of library-level procedures
   function Without_Blocks (Name : String) return String;

   --  Without the letters at the end that stand for a kind of subprogram: body of a task, protected operation, entry
   function Without_Ending (Name : String) return String;

   --  "climate.start" for climate__start__2, as the page writes the names it declared; operators in quotes
   function Expanded (Name : String) return String;

   --  The same for people: "Climate.Start"
   function Title (Name : String) return String;

   --  The same for the name of a Debug_Lines.Task_Stack: "Jobs.D.One" for jobs__d.one
   function Task_Title (Name : String) return String;

end Ada_Names;
