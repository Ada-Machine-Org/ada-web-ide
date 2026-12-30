--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Plans;
use Plans;
with Projects;
use Projects;
with References;

--  Moving a subprogram from one package to another. Names in its text and in the texts that call it get the prefix they
--  need then, and with clauses follow. Used like Refactorings.
--
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.
package Moves is

   --  Can what these symbols mean be moved? Only a subprogram that a package of the project declares, and not that of
   --  package Board.
   function Is_Movable (A : Analysis; G : References.Group) return Boolean;

   --  Moves what is named at Position to the package To, which is created if there is none.
   procedure Move_Subprogram (P : in out Plan; Doc, Position : Natural; To : String);

end Moves;
