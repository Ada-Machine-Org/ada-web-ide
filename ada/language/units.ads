--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Maps;
with Model;
use Model;
with Names;
use Names;
with Syntax;
with Tokens;
use Tokens;

--  Texts that stay in the module because a world refers to them. World_Calls makes and drops them for
--  src/ada/model.js, Worlds reads them.
--
--  New_Unit does all that depends on one text alone: tokens (Tokens), tree (Syntax), scopes and symbols (Model),
--  then the numbers of the names and the links that Worlds needs to look something up. After that a unit does not
--  change, except for the marks in Flag and Symbol.Is_Followed. So one unit can be part of several worlds.
--
--  Tokens, symbols and scopes are numbers from 0 on, as in Model, and only mean something together with their unit.
package Units is

   None : constant := Model.None;

   package Name_Lists is new Growing (Name);

   --  The two marks are only set during a call; see Worlds.Drop_Marks
   type Flags is record
      Declared : Integer := None;  --  the symbol this token declares
      Is_Busy  : Boolean := False;  --  a use clause, or a name in one, that is being looked at just now
      Is_Deep  : Boolean := False;  --  a subtype mark that is being looked for just now
      Use_At   : Integer := None;  --  where the use clause begins that this token is in; None outside of them
   end record;
   package Flag_Lists is new Growing (Flags);

   type Unit is limited record
      Slot       : Positive;  --  its number for the page and in the keys of Worlds; valid until Drop
      Tree       : Syntax.Tree;
      D          : Declarations_Of_Unit;
      Values     : Name_Lists.List;  --  of each token: its text, in lower case except for strings and characters
      Flag       : Flag_Lists.List;  --  of each token
      Decls      : Maps.Map;  --  scope and name to the first symbol; read it with First_Of
      Name       : Names.Name := Nameless;  --  in lower case; none if the text holds no unit
      Is_Body    : Boolean := False;  --  its document is that of a body; the text may say otherwise
      Has_Origin : Boolean := False;  --  the page knows it to be of the project or of a crate
   end record;
   type Unit_Access is access Unit;

   Max_Slot : constant := 2**16 - 1;  --  because Worlds.Look_Up has 16 bits for a slot in its keys

   --  Text is UTF-8, begins at index 1 and has at most Tokens.Max_Length bytes. It is copied. Syntax errors are no
   --  exception: they are in Tree.Source.Problems, and what could be read is there.
   --  Constraint_Error if all slots are in use.
   function New_Unit (Text : String; Is_Body, Has_Origin : Boolean) return Unit_Access;

   --  Gives back the memory; the slot is used again. All that may still be done with a world that holds the unit is to
   --  free it. Constraint_Error if the slot is empty.
   procedure Drop (Slot : Positive);

   --  Never null: Constraint_Error if the slot is empty
   function In_Slot (Slot : Positive) return Unit_Access;

   --  Tokens by number. V, Kind and Value may be asked for any K; outside the text they return No_Word, None (of
   --  Tokens.Kinds) and Nameless. Image needs a token that exists.
   function Size (U : Unit_Access) return Natural is (U.Tree.Source.List.Count) with Inline;
   function V (U : Unit_Access; K : Integer) return Words is (Word_At (U.Tree.Source, K)) with Inline;
   function Kind (U : Unit_Access; K : Integer) return Kinds is (Kind_At (U.Tree.Source, K)) with Inline;
   function Value (U : Unit_Access; K : Integer) return Name is
     (if K in 0 .. U.Values.Count - 1 then U.Values.Data (K) else Nameless)
     with Inline;
   function Image (U : Unit_Access; K : Natural) return String is (Tokens.Image (U.Tree.Source, K));

   --  The name of the library unit, like A.B, as it is written, but without blanks and comments.
   --  Needs U.D.Main /= None.
   function Full_Name (U : Unit_Access) return String;

   --  The first token behind the pragmas that a text may begin with
   function Behind_Pragmas (U : Unit_Access) return Natural;

   --  Of the pragma among these that names the version of Ada, like pragma Ada_2022: the token with the name, or None
   function Version_Token (U : Unit_Access) return Integer;

   --  Version_Year of that name: 2022; 0 if there is none. Ada_83 and Ada_95 count as 1983 and 1995.
   function Version_Year (U : Unit_Access) return Natural;

   --  This pragma with an empty line behind it, for a new text that takes over code of this one. "" if there is none.
   function Version_Line (U : Unit_Access) return String;

   --  Of an opening parenthesis: the closing one, or the last token. Of any other token: itself.
   function Close (U : Unit_Access; K : Natural) return Natural is (U.D.Matching.Data (K)) with Inline;

   --  The symbol of this name in Scope: the first in the order of the text; the others follow through Symbol.Next_Same.
   --  None if there is none, or if Scope is None. Looks into this scope only, not into those around it.
   function First_Of (U : Unit_Access; Scope : Integer; N : Name) return Integer;

end Units;
