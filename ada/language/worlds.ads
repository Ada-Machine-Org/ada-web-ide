--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
with Growing;
with Maps;
with Model;
use Model;
with Names;
use Names;
with Numerals;
with Syntax;
use Syntax;
with Units;
use Units;

--  What names mean. A world is the set of units one target sees: the portable packages, that target's variant of
--  Board, and the specs of the crates. Names are looked up in a world, so "undefined on the Uno only" is a normal
--  answer.
--
--  World_Calls calls it for the class World in src/ada/model.js. A world is made once: New_World, its Units, Pair.
--  Then it only answers. Neither its units nor the world change, so what was looked up once is kept in it.
--
--  This is no compiler. Visibility is a simplified form of chapter 8 of the Ada Reference Manual: a declaration
--  counts in its whole scope, also ahead of its place, and of two used packages with the same name in them the first
--  one wins, but for subprograms and literals. Only a name in a use clause does not see the use clauses behind it.
--  Subprograms are chosen from all visible ones by the arguments, not by the expected type; literals that several types
--  have by the expected type. What it cannot know, because a package's source is not here or has syntax errors, is
--  opaque and no problem.
--
--  Many answers are lists in variables of this package. The caller empties them with Reset before each call.
--  Names given to subprograms here are in lower case.
package Worlds is

   --  A symbol of a unit, or one that is known to exist although its declaration is not
   --  here (opaque)
   type Ref is record
      U : Unit_Access;
      S : Integer := Model.None;  --  in U.D.Symbols, or what sort of opaque if U is null
   end record;

   Nothing         : constant Ref := (null, Model.None);

   --  The page knows the numbers of Opaque, Opaque_Standard and Opaque_Guessed (OPAQUE in src/ada/model.js).
   Opaque          : constant Ref := (null, -2);  --  of a unit without source, or selected from something opaque
   Opaque_Standard : constant Ref := (null, -3);  --  in package Standard

   --  Not found, but it may come from a text that is not here: from a used package, or inherited from a type
   Opaque_Guessed  : constant Ref := (null, -4);

   function Is_Symbol (R : Ref) return Boolean is (R.U /= null) with Inline;
   function Is_Opaque (R : Ref) return Boolean is (R.U = null and then R.S < Model.None) with Inline;

   package Ref_Lists is new Growing (Ref);

   --  The functions from here to Next need a symbol, unless they say otherwise.
   --  Sym: valid until the unit is dropped
   type Symbol_Pointer is access all Symbol;
   function Sym (R : Ref) return Symbol_Pointer is (R.U.D.Symbols.Data (R.S)'Unchecked_Access) with Inline;

   --  A key for Maps
   function Key_Of (R : Ref) return Maps.Key is (Maps.Pair (R.U.Slot, R.S));

   --  Is_Kind and Is_Main may be asked for any Ref. Is_Main: is it the library unit of its text?
   function Is_Kind (R : Ref; K : Symbol_Kinds) return Boolean is
     (R.U /= null and then R.S >= 0 and then Sym (R).Kind = K)
     with Inline;
   function Is_Main (R : Ref) return Boolean is (R.U /= null and then R.U.D.Main = R.S);

   --  Its declaration; one of kind Error if it has none
   function Item_Of (R : Ref) return Item is
     (if Sym (R).Item = Model.None then (others => <>) else R.U.Tree.Items.Data (Sym (R).Item));

   function Is_Record (R : Ref) return Boolean is
     (Item_Of (R).Kind = Type_Decl and then R.U.Tree.Parts.Data (Item_Of (R).Last_Part).Closes);

   --  Parameter I, from 0 on, or Nothing
   function Parameter_Of (R : Ref; I : Natural) return Ref is
     (if I < Sym (R).Parameters then (R.U, Sym (R).First_Parameter + I) else Nothing);

   --  The library unit of U; its S is None if the text has none.
   function Main (U : Unit_Access) return Ref is ((U, U.D.Main));

   --  The scope of what can be selected from R, or None
   function Members_Of (R : Ref) return Integer is (if Sym (R).Has_Members then Sym (R).Inside else Model.None);

   --  The first symbol of a scope of U, and the one behind R in the same scope; None if there is none. Scope may be
   --  None.
   function First_In (U : Unit_Access; Scope : Integer) return Integer is
     (if Scope = Model.None then Model.None else U.D.Scopes.Data (Scope).First);
   procedure Next (R : in out Ref);

   --  A declaration and what completes it: spec and body, or private and full view
   type Link is record
      Declaration, Completion : Ref;

      --  If not, only the declaration can be found from the completion. False for parameters and members, which are
      --  linked because what they belong to is, and for the parameters of an accept statement, which stand for those of
      --  the entry.
      Is_Both                 : Boolean;
   end record;
   package Link_Lists is new Growing (Link);

   package Unit_Lists is new Growing (Unit_Access);

   --  What a name can mean: nothing, one symbol, or First and all of the same name in
   --  its scope, which follow through Symbol.Next_Same
   type Meanings is record
      First  : Ref;
      Is_All : Boolean := False;
   end record;
   package Meaning_Lists is new Growing (Meanings);

   --  A segment of a list that is named where it is used
   type Segment is record
      First, Last : Natural := 0;  --  First .. Last - 1
   end record;
   package Segment_Lists is new Growing (Segment);

   type World is limited record
      Units                     : Unit_Lists.List;  --  not owned: Free leaves them alone
      Specs, Bodies             : Unit_Lists.List;  --  of the packages and procedures, by their names in the maps
      Spec_Of, Body_Of          : Maps.Map;  --  full name to the index in Specs and Bodies
      Links                     : Link_Lists.List;
      Declared_At, Completed_At : Maps.Map;  --  symbol to link: from the completion, from the declaration
      Cache                     : Maps.Map;  --  unit, scope and name to a meaning, an index in Meanings
      Cache_In_Uses             : Maps.Map;  --  the same in use clauses: unit, first token of the clause, name
      Meanings                  : Meaning_Lists.List;
      Origins                   : Ref_Lists.List;  --  types whose literals and operations others inherit
      Origins_Of                : Maps.Map;  --  scope or type to its segment of them, an index in Segments
      Withed                    : Maps.Map;  --  unit to the names its with clauses reach, an index in Segments
      Segments                  : Segment_Lists.List;  --  of Withed_Names or of Origins
      Withed_Names              : Name_Lists.List;
      Shared                    : Maps.Map;  --  names of literals that another literal or a function has too
      Overloaded                : Maps.Map;  --  names of subprograms that another one or a literal has too
      Absent_Units              : Name_Lists.List;  --  crates whose specs are not here; set before Resolve
   end record;
   type World_Access is access World;

   --  Units come next, then Pair
   function New_World return World_Access;

   --  Sorts Units into Specs and Bodies and finds the completion of every declaration. Links the parameters of accept
   --  statements to those of their entries. To be called once.
   --  Of several units with the same name and side the first one counts; texts without a unit are left out. The body of
   --  a library subprogram counts as a body only if its spec comes ahead of it in Units, else as the spec. A package
   --  in the document of a body (Unit.Is_Body) counts as a body, whatever the text says.
   procedure Pair (W : in out World);

   --  W becomes null. Does not look at the units, which may already be gone.
   procedure Free (W : in out World_Access);

   --  The spec or body with this full name, or null
   function Spec (W : World; N : Name) return Unit_Access;
   function Body_Unit (W : World; N : Name) return Unit_Access;

   --  The declaration that R completes, or R itself
   function Canonical (W : World; R : Ref) return Ref;

   --  The body or full view of R, or Nothing. Parameters and members have none, see Link.
   function Completion (W : World; R : Ref) return Ref;

   --  What the simple name N can mean in Scope of Scope_Unit, looked for in this order: the scopes from there outwards,
   --  into the spec and the parent units; units with a with clause, U itself and its parents; packages with a use
   --  clause; package Standard; literals and operations that derived types inherit, or that `use all type` opens up.
   --  First is Nothing if it is not declared, or one of the opaque ones.
   --  U is the unit whose context clauses count. It has to be Scope_Unit: answers are kept by Scope_Unit alone.
   --  Use_At is for a name in a use clause of U: the token where that clause begins. Of the use clauses of U only those
   --  ahead of it count then.
   --  Constraint_Error if Scope is negative and Use_At is None.
   function Look_Up
     (W : in out World; N : Name; Scope : Integer; Scope_Unit, U : Unit_Access; Use_At : Integer := Model.None)
      return Meanings;

   --  What an instance, a formal package or the renaming of a package stands for, through any number of them; else R
   --  itself. Nothing if that is not declared, opaque if its source is not here. If texts rename in circles, it is one
   --  of the symbols in the circle.
   function Follow (W : in out World; R : Ref) return Ref;

   --  The type or subtype in the declaration of an object, parameter, component or literal, or the result type of a
   --  function. Nothing if there is none, if its declaration is not here (as for Integer), and for anonymous arrays.
   --  For an anonymous access type it is the type behind it.
   function Type_Of (W : in out World; R : Ref) return Ref;

   --  The units that U may name, as a segment of Withed_Names: from its with clauses, those of its spec and of its
   --  parents' specs, and the parents themselves. Full names, each once; whether such a unit exists is not checked.
   function Withed (W : in out World; U : Unit_Access) return Segment;

   --  Answers that are lists end up here, from the count before the call on
   Found : Ref_Lists.List;

   --  What can be named at token K of U, for completion: innermost first, then used packages, then units with a with
   --  clause (of A.B only A). Of each name only the first one, so no overloads. Without package Standard.
   --  K may be behind the last token and then counts as that one.
   procedure Find_Visible (W : in out World; U : Unit_Access; K : Integer);

   --  What can be written behind R and a dot: of a package, task or protected unit what is not private, and child
   --  units; of an object or function the components, first those of its type, then those of the types it is made
   --  from. Of a private type they are those of its full view, wherever that is. Nothing is found if R is opaque or a
   --  type, as nothing can be selected from a type. For the components of a type see No_Member.
   procedure Find_Members (W : in out World; R : Ref);

   --  A dotted name and what its parts mean
   type Part is record
      Tok     : Integer;
      Means   : Meanings;  --  First is Nothing if it is not declared
      Sym     : Ref;  --  the one that is meant, chosen from Means by the arguments
      From    : Ref;  --  what it is selected from: Sym of the part before it
      Is_Next : Boolean;  --  is selected from something
   end record;
   package Part_Lists is new Growing (Part);

   --  Table (I).Field: the parentheses, and what is in front of them
   type Skipped_Range is record
      Open, Close : Integer;
      Of_What     : Ref;
   end record;
   package Skipped_Lists is new Growing (Skipped_Range);

   type Name_End is record
      Last : Ref;  --  what the whole name means; Nothing if one of its parts is not declared
      Tok  : Integer;  --  its last token; it ends at a selected part that is not declared
   end record;

   Parts   : Part_Lists.List;  --  like Found
   Skipped : Skipped_Lists.List;

   --  Reads the name that starts at token K as it would be read in Scope of U, and fills Parts and Skipped. Parentheses
   --  within the name are stepped over and noted in Skipped; with Is_Plain the name ends ahead of them.
   --  If the first part is not declared, it is the only one in Parts, but Result.Tok is still the end of the whole
   --  name. If there is no token K, nothing is added to Parts.
   procedure Read_Parts
     (W : in out World; U : Unit_Access; K, Scope : Integer; Is_Plain : Boolean; Result : out Name_End);

   --  The same, but leaves Parts and Skipped as they were. Scope belongs to Scope_Unit, which has to be U: see Look_Up.
   function Name_At
     (W          : in out World;
      U          : Unit_Access;
      K          : Integer;
      Scope      : Integer;
      Scope_Unit : Unit_Access;
      Is_Plain   : Boolean := False)
      return Name_End;

   --  The same in the scope where the name stands
   function Name_At (W : in out World; U : Unit_Access; K : Integer) return Name_End;

   type Token_Of_Unit is record
      U : Unit_Access;
      K : Integer;
   end record;
   package Token_Lists is new Growing (Token_Of_Unit);

   --  Tokens where more than one overloaded subprogram fits, or none of several. The first one was taken; a refactoring
   --  must not trust it.
   --  Also calls that do not go with the subprogram that was taken, while another one further out has the same name.
   --  They get no problem (No_Param, Out_Of_Range).
   --  And literals that several types have, where the place does not tell which type is expected.
   Unsure : Token_Lists.List;

   --  Appends to List the subprograms and literals that token K of U can mean if the arguments and the expected type are
   --  left aside, each once and as Canonical returns it. From is what K is selected from, if it is. Is_All is False if
   --  there can be more, from a package that is not here.
   procedure Find_Meanings
     (W : in out World; U : Unit_Access; K : Integer; From : Ref; List : in out Ref_Lists.List; Is_All : out Boolean);

   --  From here to Resolve it is about all names of a unit.
   --  Codes: the page has a list of names in this order (CODES in src/ada/model.js).
   --    No_Unit       a with clause for a unit that is not here; Name: the unit
   --    No_Param      `Name => ...` in a call or instance without this parameter; Near: those there are
   --    Missing_With  a unit of the world or a predefined one without a with clause; Name: the unit
   --    Undefined     Near: what is visible there
   --    No_Member     not declared in what it is selected from; Owner: that, Near: its members. Also a component
   --                  clause for something that is no component; Owner: the type, Near: its components
   --    Out_Of_Range  an integer literal outside of a type with literal bounds; Low, High: these
   type Codes is (No_Unit, No_Param, Missing_With, Undefined, No_Member, Out_Of_Range);

   type Problem is record
      From, Tok : Integer;  --  tokens: the first and the last one it is about
      Code      : Codes;
      Message   : Ada.Strings.Unbounded.Unbounded_String;
      Name      : Ada.Strings.Unbounded.Unbounded_String;  --  of a unit
      Owner     : Ref;
      Near      : Segment;  --  of Found: what may have been meant
      Low, High : Numerals.Number := 0.0;  --  of Out_Of_Range
   end record;
   package Problem_Lists is new Growing (Problem);
   Problems : Problem_Lists.List;

   --  Refs and Known have one element for each token of the unit.
   Refs     : Ref_Lists.List;  --  what each token means
   Order    : Number_Lists.List;  --  tokens in the order in which they got a meaning
   Known    : Number_Lists.List;  --  1 for tokens that need none, or whose declaration is not here

   --  Finds out what every name in U means and what is wrong with it, and fills Refs, Order, Known, Problems, Found and
   --  Unsure. They must be empty, see Reset. U is one of W.Units.
   procedure Resolve (W : in out World; U : Unit_Access);

   --  Empties the lists above
   procedure Reset;

   --  Drops the marks that an exception has left: those in units and symbols that keep a search from running in
   --  circles. A mark that stays would hide a clause, a type or a renaming from later calls. To be called after each
   --  exception from a call with W.
   procedure Drop_Marks (W : in out World);

   --  Lists with one blank between two names, in lower case. The page gets them too (call "names" of Language).
   --  Standard_Names is what counts as declared in package Standard; Predefined_Names are the roots of the library
   --  units that come with the compiler, whose specs are not here.
   Standard_Names   : constant String :=
     "ascii long_long_long_integer integer natural positive boolean true false character string float duration "
       & "long_integer long_long_integer short_integer short_short_integer long_float long_long_float short_float "
       & "wide_character wide_string wide_wide_character wide_wide_string constraint_error program_error storage_error "
       & "tasking_error universal_integer standard";
   Predefined_Names : constant String := "ada system interfaces gnat standard";

   function Is_Standard (N : Name) return Boolean;
   function Is_Predefined (N : Name) return Boolean;

end Worlds;
