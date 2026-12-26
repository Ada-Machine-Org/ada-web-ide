--  SPDX-License-Identifier: AGPL-3.0-or-later

--  Texts that stay in the module because a world refers to them.

with Growing;
with Maps;
with Model;
use Model;
with Names;
use Names;
with Syntax;
with Tokens;
use Tokens;

package Units is

   None : constant := Model.None;

   package Name_Lists is new Growing (Name);
   type Flags is record
      Declared : Integer := None;  --  the symbol this token declares
      Is_Busy  : Boolean := False;  --  a use clause that is being looked at just now
      Is_Deep  : Boolean := False;  --  a subtype mark that is being looked for just now
      Use_At   : Integer := None;  --  where the use clause begins that this token is in
   end record;
   package Flag_Lists is new Growing (Flags);

   type Unit is limited record
      Slot       : Positive;
      Tree       : Syntax.Tree;
      D          : Declarations_Of_Unit;
      Values     : Name_Lists.List;  --  of each token: its text, in lower case except for strings and characters
      Flag       : Flag_Lists.List;  --  of each token
      Decls      : Maps.Map;  --  scope and name to the first symbol
      Name       : Names.Name := Nameless;  --  in lower case; none if the text holds no unit
      Is_Body    : Boolean := False;  --  its document is that of a body
      Has_Origin : Boolean := False;
   end record;
   type Unit_Access is access Unit;

   Max_Slot : constant := 2**16 - 1;

   function New_Unit (Text : String; Is_Body, Has_Origin : Boolean) return Unit_Access;
   procedure Drop (Slot : Positive);
   function In_Slot (Slot : Positive) return Unit_Access;

   function Size (U : Unit_Access) return Natural is (U.Tree.Source.List.Count) with Inline;
   function V (U : Unit_Access; K : Integer) return Words is (Word_At (U.Tree.Source, K)) with Inline;
   function Kind (U : Unit_Access; K : Integer) return Kinds is (Kind_At (U.Tree.Source, K)) with Inline;
   function Value (U : Unit_Access; K : Integer) return Name is
     (if K in 0 .. U.Values.Count - 1 then U.Values.Data (K) else Nameless)
     with Inline;
   function Image (U : Unit_Access; K : Natural) return String is (Tokens.Image (U.Tree.Source, K));
   function Full_Name (U : Unit_Access) return String;  --  as it is written

   --  Of an opening parenthesis: the closing one, or the last token
   function Close (U : Unit_Access; K : Natural) return Natural is (U.D.Matching.Data (K)) with Inline;

   function First_Of (U : Unit_Access; Scope : Integer; N : Name) return Integer;  --  symbol of this name in Scope

end Units;
