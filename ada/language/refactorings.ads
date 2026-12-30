--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Syntax;
with Names;
use Names;
with Plans;
use Plans;
with Projects;
use Projects;
with Units;
use Units;

--  The refactorings, but for moving a subprogram (Moves) and fixing a problem (Quick_Fixes).
--
--  Each works on a plan after Plans.Start: it either refuses it with a reason for people, or fills it and verifies it.
--  Documents are numbers in P.Base. Positions are UTF-16 units, as the page sends them. New names come as they were
--  typed.
--
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.
package Refactorings is

   --  Gives what is named at Position another name, wherever it is meant. A package takes its child packages and its
   --  files along. In_Comments: also where the name stands in a comment of a text that uses it.
   --  With_Overloads: also the other subprograms and literals of this name that are visible where it is used, as far as
   --  they belong to the project. Without it, a place that may mean one of them stops the renaming.
   procedure Rename
     (P              : in out Plan;
      Doc, Position  : Natural;
      New_Name       : String;
      In_Comments    : Boolean;
      With_Overloads : Boolean := False);

   --  Makes a procedure of the statements that From .. To touches. It goes ahead of the subprogram, or into it if it
   --  needs something that is only there. Variables become parameters.
   procedure Extract_Procedure (P : in out Plan; Doc, From, To : Natural; New_Name : String);

   --  Gives an expression a name. Is_All: also where the same literal stands elsewhere in the subprogram
   procedure Extract_Constant (P : in out Plan; Doc, From, To : Natural; New_Name : String; Is_All : Boolean);

   --  The expression that Extract_Constant would take, as First .. Last - 1. First is -1 if there is none.
   function Constant_At (U : Unit_Access; From, To : Natural) return Syntax.Token_Range;

   --  Adds the names of the parameters to the call around Position, or removes them.
   procedure Toggle_Named (P : in out Plan; Doc, Position : Natural);

   --  Removes with clauses that nobody needs, adds the missing ones and sorts them, one name each. Shown: the analysis
   --  that says which; it knows only the selected targets.
   procedure Organize_Withs (P : in out Plan; Doc : Natural; Shown : Analysis);

   --  Writes bodies for what the package of Doc declares without one. Only: of the subprograms with this name
   procedure Create_Body (P : in out Plan; Doc : Natural; Only : Name := Nameless);

   --  Declares the procedure that is called at Position, of which X says that it is not there.
   procedure Create_Subprogram (P : in out Plan; Doc : Natural; X : Projects.Problem);

   --  From here on for Moves and Quick_Fixes

   --  Why a package cannot have this name: its first part belongs to a crate or to the language. "" if it can.
   function Is_Foreign (Unit_Name : String) return String;

   --  Adds with clauses for these names to document Doc, unless they are there, and takes those in Old away.
   --  Edits are added to List.
   procedure Edit_Withs
     (List : in out Edit_Lists.List; U : Unit_Access; Doc : Natural; New_Names, Old : Name_Lists.List);

   --  Puts Text at the end of the visible part of a package, or of the declarations of a body.
   procedure Insert_Before_End (P : in out Plan; Doc : Natural; Text : String);

   --  A package body that holds Text
   function New_Body (Unit_Name, Text : String) return String;

   --  Is something in this list already?
   function Has (L : Name_Lists.List; N : Name) return Boolean is
     (for some I in 0 .. L.Count - 1 => L.Data (I) = N);
   procedure Include (L : in out Name_Lists.List; N : Name);

end Refactorings;
