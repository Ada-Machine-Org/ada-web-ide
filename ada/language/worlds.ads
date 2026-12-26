--  SPDX-License-Identifier: AGPL-3.0-or-later

--  A world is the set of units one target sees: the portable packages, that target's
--  variant of Board, and the specs of the crates. Names are looked up in a world, so
--  "undefined on the Uno only" is a normal answer.

with Ada.Strings.Unbounded;
with Growing;
with Maps;
with Model;
use Model;
with Names;
use Names;
with Numerals;
with Units;
use Units;

package Worlds is

   --  A symbol of a unit, or one that is known to exist although its declaration is not
   --  here (opaque)
   type Ref is record
      U : Unit_Access;
      S : Integer := Model.None;
   end record;
   Nothing         : constant Ref := (null, Model.None);
   Opaque          : constant Ref := (null, -2);
   Opaque_Standard : constant Ref := (null, -3);
   Opaque_Guessed  : constant Ref := (null, -4);

   function Is_Symbol (R : Ref) return Boolean is (R.U /= null) with Inline;
   function Is_Opaque (R : Ref) return Boolean is (R.U = null and then R.S < Model.None) with Inline;

   package Ref_Lists is new Growing (Ref);

   type Link is record
      Declaration, Completion : Ref;
      Is_Both                 : Boolean;  --  else only the declaration can be found from the completion
   end record;
   package Link_Lists is new Growing (Link);

   package Unit_Lists is new Growing (Unit_Access);

   --  What a name can mean: nothing, one symbol, or First and all of the same name in
   --  its scope
   type Meanings is record
      First  : Ref;
      Is_All : Boolean := False;
   end record;
   package Meaning_Lists is new Growing (Meanings);

   type Segment is record
      First, Last : Natural := 0;  --  First .. Last - 1
   end record;
   package Segment_Lists is new Growing (Segment);

   type World is limited record
      Units                     : Unit_Lists.List;
      Specs, Bodies             : Unit_Lists.List;  --  of the packages and procedures, by their names in the maps
      Spec_Of, Body_Of          : Maps.Map;
      Links                     : Link_Lists.List;
      Declared_At, Completed_At : Maps.Map;  --  symbol to link
      Cache                     : Maps.Map;  --  unit, scope and name to a meaning
      Cache_In_Uses             : Maps.Map;  --  unit, use clause and name to a meaning
      Meanings                  : Meaning_Lists.List;
      Origins                   : Ref_Lists.List;  --  types whose literals and operations others inherit
      Origins_Of                : Maps.Map;  --  scope or type to its segment of them
      Withed                    : Maps.Map;  --  unit to the names its with clauses reach
      Segments                  : Segment_Lists.List;
      Withed_Names              : Name_Lists.List;
      Absent_Units              : Name_Lists.List;  --  names of crates whose specs are not here
   end record;
   type World_Access is access World;

   function New_World return World_Access;  --  Units come next, then Pair
   procedure Pair (W : in out World);
   procedure Free (W : in out World_Access);

   function Canonical (W : World; R : Ref) return Ref;
   function Completion (W : World; R : Ref) return Ref;
   function Look_Up  --  Use_At: where the use clause of U begins that the name is in
     (W : in out World; N : Name; Scope : Integer; Scope_Unit, U : Unit_Access; Use_At : Integer := Model.None)
      return Meanings;
   function Follow (W : in out World; R : Ref) return Ref;
   function Type_Of (W : in out World; R : Ref) return Ref;
   function Withed (W : in out World; U : Unit_Access) return Segment;  --  of Withed_Names

   --  Answers that are lists end up here, from the count before the call on
   Found : Ref_Lists.List;
   procedure Find_Visible (W : in out World; U : Unit_Access; K : Integer);
   procedure Find_Members (W : in out World; R : Ref);

   --  A dotted name and what its parts mean
   type Part is record
      Tok     : Integer;
      Means   : Meanings;  --  First is Nothing if it is not declared
      Sym     : Ref;  --  the one that is meant
      From    : Ref;  --  what it is selected from
      Is_Next : Boolean;  --  is selected from something
   end record;
   package Part_Lists is new Growing (Part);
   type Skipped_Range is record  --  Table (I).Field
      Open, Close : Integer;
      Of_What     : Ref;
   end record;
   package Skipped_Lists is new Growing (Skipped_Range);
   type Name_End is record
      Last : Ref;
      Tok  : Integer;
   end record;

   Parts   : Part_Lists.List;  --  like Found
   Skipped : Skipped_Lists.List;
   procedure Read_Parts  --  fills them
     (W : in out World; U : Unit_Access; K, Scope : Integer; Is_Plain : Boolean; Result : out Name_End);
   function Name_At  --  leaves them as they were
     (W          : in out World;
      U          : Unit_Access;
      K          : Integer;
      Scope      : Integer;
      Scope_Unit : Unit_Access;
      Is_Plain   : Boolean := False)
      return Name_End;
   function Name_At (W : in out World; U : Unit_Access; K : Integer) return Name_End;

   --  Tokens where more than one overloaded subprogram fits
   type Token_Of_Unit is record
      U : Unit_Access;
      K : Integer;
   end record;
   package Token_Lists is new Growing (Token_Of_Unit);
   Unsure : Token_Lists.List;

   --  All names of a unit
   type Codes is (No_Unit, No_Param, Missing_With, Undefined, No_Member, Out_Of_Range);
   type Problem is record
      From, Tok : Integer;  --  tokens
      Code      : Codes;
      Message   : Ada.Strings.Unbounded.Unbounded_String;
      Name      : Ada.Strings.Unbounded.Unbounded_String;  --  of a unit
      Owner     : Ref;
      Near      : Segment;  --  of Found: what may have been meant
      Low, High : Numerals.Number := 0.0;  --  of Out_Of_Range
   end record;
   package Problem_Lists is new Growing (Problem);
   Problems : Problem_Lists.List;
   Refs     : Ref_Lists.List;  --  what each token means
   Order    : Number_Lists.List;  --  tokens in the order in which they got a meaning
   Known    : Number_Lists.List;  --  1 for tokens that need none, or whose declaration is not here
   procedure Resolve (W : in out World; U : Unit_Access);

   procedure Reset;  --  empties the lists above
   procedure Drop_Marks (W : in out World);  --  that an exception has left

   Standard_Names   : constant String :=
     "ascii long_long_long_integer integer natural positive boolean true false character string float duration "
       & "long_integer long_long_integer short_integer short_short_integer long_float long_long_float short_float "
       & "wide_character wide_string wide_wide_character wide_wide_string constraint_error program_error storage_error "
       & "tasking_error universal_integer standard";
   Predefined_Names : constant String := "ada system interfaces gnat standard";

end Worlds;
