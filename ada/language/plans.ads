--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Growing;
with Model;
with Names;
use Names;
with Projects;
use Projects;
with Units;
use Units;
with Worlds;

--  A change of a whole project that is worked out before it is offered. A refactoring runs like this:
--
--     1. Start analyses the project as it is.
--     2. The refactoring says what to change: Add, Create, and the fields Renamed and Removed. If that is not possible,
--        Refuse gives the reason, and nothing further counts.
--     3. Verify applies the changes to a copy, lays the changed texts out, and analyses that. If something is wrong
--        then that was right before, or if a name means something else, the plan is refused with the reason.
--
--  The page gets what is in a plan through Project_Calls and shows it, or puts Next in place of the project.
package Plans is

   --  Bytes From .. To - 1 of document Doc become Insert.
   type Edit is record
      Doc, From, To : Natural;
      Insert        : Unbounded_String;
   end record;
   package Edit_Lists is new Growing (Edit);

   type New_Document is record
      Id   : Name;
      Text : Unbounded_String;
   end record;
   package New_Document_Lists is new Growing (New_Document);

   type Plan is limited record
      Base   : Project;  --  as it is; documents are numbered like here
      Before : Analysis_Access;  --  a full one of Base

      Error : Unbounded_String;  --  why not; empty if the plan can be used

      --  For people. Summary: the new declaration; Where: where it goes
      Title, Summary, Where : Unbounded_String;

      Edits   : Edit_Lists.List;
      Created : New_Document_Lists.List;
      Renamed : Name_Lists.List;  --  by document: its new id, or Nameless
      Removed : Model.Number_Lists.List;  --  documents

      New_Name : Unbounded_String;  --  of a renaming, else empty

      --  How many places and packages a renaming changes, and how often the name occurs in comments; how many equal
      --  expressions there are besides the one that becomes a constant. -1 if it does not apply
      Count, Packages, In_Comments, Repeated : Integer := -1;

      --  How many other declarations of the project overload the one that is renamed; also set if P is refused for a
      --  place that is not clear
      Overloads : Integer := -1;

      --  Where to go afterwards: a document of Next, and there to the declaration of Find or to a position in UTF-16
      --  units, if there is one
      Focus    : Name := Nameless;
      Find     : Unbounded_String;
      Position : Integer := -1;

      --  After Verify
      Next  : Project;
      After : Analysis_Access;  --  a full one of Next
      Made  : Worlds.Unit_Lists.List;  --  the texts of Next that are not in Base; they belong to the plan
   end record;

   function Is_Refused (P : Plan) return Boolean is (Length (P.Error) > 0);

   --  Copies Base and analyses it.
   procedure Start (P : in out Plan; Base : Project);

   procedure Refuse (P : in out Plan; Reason : String);

   procedure Add (P : in out Plan; Doc, From, To : Natural; Insert : String);
   procedure Create (P : in out Plan; Id : Name; Text : String);

   --  Same_Tokens: the change only replaces names by names, and every name has to go on meaning what it did.
   --  Does nothing if P is refused already.
   procedure Verify (P : in out Plan; Same_Tokens : Boolean := False);

   --  Changes texts of Next once more, after Verify. The documents in Edits are those of Next.
   --  Refuses the plan if something is wrong now that was not wrong in Before.
   procedure Amend (P : in out Plan; Edits : Edit_Lists.List);

   --  Where something is, for messages: like Fragments.Where_Is, or the id of the document
   function Place_Of (A : Analysis; Doc : Natural; Position_Unit : Natural) return String;

   --  Gives everything back that belongs to the plan. After_Exception: a call may have been broken off, so marks in
   --  the texts have to be dropped as well.
   procedure Free (P : in out Plan; After_Exception : Boolean := False);

end Plans;
