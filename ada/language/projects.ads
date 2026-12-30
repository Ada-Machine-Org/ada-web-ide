--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Growing;
with Maps;
with Model;
use Model;
with Names;
use Names;
with Units;
use Units;
with Worlds;
use Worlds;

--  A project and what is wrong with it. A project is a set of packages and at most one procedure outside of them; file
--  names, project files and manifests are derived from that and never edited.
--
--  Analyse makes one world for each selected target, resolves the names of every document in it, and collects the
--  problems. The page gets the result through Project_Calls; Plans and Refactorings work on it here.
--
--  Texts are units (package Units) that somebody else owns. An analysis refers to them and must not be used after one
--  of them was dropped, except to free it.
package Projects is

   --  A document: one side of a package, or the procedure. The page writes its id like climate.alarm#body or
   --  board@pico#spec. Package Board has one variant for each target.
   type Document is record
      Id        : Name;
      Unit_Name : Name;  --  in lower case
      Board     : Name := Nameless;  --  the id of the target
      Side      : Sides;  --  In_Spec or In_Body
      U         : Unit_Access;
   end record;
   package Document_Lists is new Growing (Document);

   --  Constraint_Error if Id is not one
   function Document_Of (Id : Name; U : Unit_Access) return Document;
   function Id_Of (Unit_Name : Name; Side : Sides; Board : Name := Nameless) return Name;

   --  A name in lower case as people write it: Climate.Alarm_Time
   function Title (N : Name) return String;

   --  The library: crates whose sources are here, those of the IDE and those loaded from an index. There is one at a
   --  time. The page sets it, and again when it has changed.
   type Crate is limited record
      Name      : Names.Name;
      Is_Loaded : Boolean;  --  from an index; counts only for a project that plans just this release
      Specs     : Unit_Lists.List;
      Roots     : Maps.Map;  --  the first parts of the names of its packages
      Files     : Maps.Map;  --  names of its files
   end record;
   type Crate_Access is access Crate;
   package Crate_Lists is new Growing (Crate_Access);
   Library : Crate_Lists.List;

   --  Empties the library, and adds a crate to its end. The units are not touched.
   procedure Clear_Library;
   procedure Add_Crate (Name : Names.Name; Is_Loaded : Boolean);

   --  Adds a spec to the last crate: File is its name, U what is in it.
   procedure Add_Spec (File : String; U : Unit_Access);

   --  Notes that the last crate has a file of this name, a spec or not.
   procedure Add_File (File : String);

   --  The crate that a spec belongs to, or null
   function Crate_Of (U : Unit_Access) return Crate_Access;

   --  File name of a unit, as GNAT wants it. Children of A, G, I and S get a tilde, because a-, g-, i- and s- are the
   --  runtime's.
   function File_Name (Unit_Name : Name; Side : Sides) return String;

   type Project is limited record
      Name     : Names.Name := Nameless;  --  as it is written
      Selected : Number_Lists.List;  --  its targets, as in Targets.All_Targets
      Profile  : Integer := 0;  --  its rank
      Crates   : Name_Lists.List;  --  those the person asked for
      Loaded   : Number_Lists.List;  --  crates of the library that its plan names, as indexes
      Docs     : Document_Lists.List;
   end record;

   --  Is it the name of the project's procedure: Main, or that of the project?
   function Is_Main_Name (P : Project; N : Name) return Boolean;

   --  Both, for messages: "Main or Blink"
   function Main_Names (P : Project) return String;

   --  Has the document a name that cannot be changed? That of Board, or of the procedure.
   function Is_Fixed (P : Project; D : Document) return Boolean;

   procedure Free (P : in out Project);

   --  Those from No_Unit to Out_Of_Range are the ones of Worlds.
   type Problem_Codes is
     (Syntax_Error, Wrong_Unit, Crate_Name, No_Unit, No_Param, Missing_With, Undefined, No_Member, Out_Of_Range,
      Needs_Runtime, Other_Target, Other_Crate, Text_IO, Extra_Body, No_Body, Duplicate, Not_Pure, No_Board,
      Crate_Target, Unused_With, Unused);

   --  As the page calls it
   function Image (C : Problem_Codes) return String;

   type Target_Set is mod 2**32;  --  bit I: the world with this number

   type Problem is record
      From, To   : Natural := 0;  --  UTF-16 units
      Code       : Problem_Codes;
      Is_Warning : Boolean := False;
      Message    : Unbounded_String;
      On         : Target_Set := 0;  --  none if it does not depend on a target

      --  What the page or a fix has to know, depending on the code
      Tok        : Integer := -1;  --  of a problem from Worlds: the last token
      Name       : Names.Name := Nameless;  --  of the unit
      Owner      : Ref;  --  what something is not a member of
      Sym        : Ref;  --  the declaration
      About      : Names.Name := Nameless;  --  the statement of src/platform/runtimes.js that explains it
      Crate      : Names.Name := Nameless;
   end record;
   package Problem_Lists is new Growing (Problem);

   --  What the names of a document mean in one world; the lists are those of Worlds.Resolve
   type Meanings_Of_Names is limited record
      Refs  : Ref_Lists.List;
      Order : Number_Lists.List;
      Known : Number_Lists.List;
   end record;
   type Meanings_Access is access Meanings_Of_Names;
   package Meanings_Lists is new Growing (Meanings_Access);

   type World_Of_Target is limited record
      Target : Natural;
      W      : World_Access;
      Crates : Number_Lists.List;  --  those of the library whose specs are in it
      Meant  : Meanings_Lists.List;  --  by document; null for those that this target does not see
      Unsure : Token_Lists.List;
      Doubts : Maps.Map;  --  the same, by unit and token
   end record;
   type Target_Access is access World_Of_Target;
   package Target_World_Lists is new Growing (Target_Access);

   type Problems_Of_Document is limited record
      List : Problem_Lists.List;
   end record;
   type Problems_Access is access Problems_Of_Document;
   package Problems_Lists is new Growing (Problems_Access);

   type Analysis is limited record
      Docs       : Document_Lists.List;
      Doc_At     : Maps.Map;  --  slot of a unit to its document
      Worlds     : Target_World_Lists.List;
      Problems   : Problems_Lists.List;  --  by document; sorted by place

      --  Documents in the order in which the first problem was found
      Order      : Number_Lists.List;

      --  Documents without syntax errors that made the analysis stumble: a mistake in this module, not in the text
      Stumbled   : Number_Lists.List;

      --  False if somebody else frees the worlds: the page, which keeps them for longer than the analysis
      Owns_Worlds : Boolean := True;
   end record;
   type Analysis_Access is access Analysis;

   --  Is_Full: for refactorings. It looks at every variant of Board, also those of targets that are not selected, and
   --  under the largest runtime, so that only what a refactoring breaks is found.
   function Analyse (P : Project; Is_Full : Boolean := False) return Analysis_Access;

   procedure Free (A : in out Analysis_Access);

   --  The document with this id, or -1
   function Find (A : Analysis; Id : Name) return Integer;

   --  The document of a unit, or -1 for that of a crate
   function Doc_Of (A : Analysis; U : Unit_Access) return Integer;

   --  What token K of a document means in a world: Nothing if it is no name, or not declared, or the target does not
   --  see the document.
   function Meaning (T : World_Of_Target; Doc : Natural; K : Integer) return Ref is
     (if T.Meant.Data (Doc) = null or else K not in 0 .. T.Meant.Data (Doc).Refs.Count - 1
      then Nothing
      else T.Meant.Data (Doc).Refs.Data (K));

   function Sees (T : World_Of_Target; Doc : Natural) return Boolean is (T.Meant.Data (Doc) /= null);

   --  The first world that sees the document. Constraint_Error if none does.
   function World_With (A : Analysis; Doc : Natural) return Target_Access;

   --  Does the spec declare anything that a body has to complete? Except: a symbol that does not count
   function Needs_Body (W : World; Spec : Unit_Access; Except : Ref := Nothing) return Boolean;

   --  Is it a declaration that has to have a body somewhere? Is_Imported: has it one in another language?
   function Is_Open (R : Ref) return Boolean;
   function Is_Imported (R : Ref) return Boolean;

   --  A name in a with clause as it is written, without blanks. I: in U.D.Withs
   function With_Name (U : Unit_Access; I : Natural) return String;

   --  What the misspelt name of a problem of Worlds was probably meant to be; "" if nothing is close
   function Suggestion (A : Analysis; Doc : Natural; P : Problem) return String;

end Projects;
