--  SPDX-License-Identifier: AGPL-3.0-or-later

--  The declaration pass over one text: its scopes and symbols, independent of every
--  other text. Symbols, scopes and items are numbers here; -1 is none.

with Growing;
with Names;
with Syntax;
use Syntax;

package Model is

   None : constant := -1;

   type Symbol_Kinds is
     (Package_Symbol, Subprogram_Symbol, Task_Symbol, Protected_Symbol, Type_Symbol, Literal, Object, Parameter,
      Component, Exception_Symbol, Label_Symbol);
   type Sides is (Neither, In_Spec, In_Body);

   No_Range : constant Token_Range := (-1, -1);
   function Is_Set (R : Token_Range) return Boolean is (R.First >= 0);

   type Symbol is record
      Kind : Symbol_Kinds;
      Tok : Integer := None;  --  its name
      Scope : Integer := None;  --  where it is declared; none for a library unit
      Item : Integer := None;
      Side : Sides := Neither;
      Is_Private, Is_Generic, Is_Instance, Is_Function, Is_Entry, Is_Complete, Is_Abstract, Is_Subtype, Is_Constant,
      Is_Loop, Is_Handler, Is_Callback, Is_Formal : Boolean :=
        False;
      Has_Mode : Boolean := False;  --  declared like an object
      Mode, Subtype_Mark, Init, Definition : Token_Range;
      Target : Integer := None;  --  of a renaming or an instance: the name it stands for
      Profile_End : Integer := None;
      Has_Profile : Boolean := False;  --  perhaps without parameters
      First_Parameter, Parameters : Natural := 0;  --  they follow each other among the symbols
      Owner : Integer := None;  --  of a parameter or a component
      Index : Integer := None;  --  among the parameters
      Of_Type : Integer := None;  --  of a literal
      Inside : Integer := None;  --  the scope of its own
      Has_Members : Boolean := False;  --  that scope can be selected from
      Formals : Integer := None;  --  the scope of the formals of a generic
      Has_Full : Boolean := False;  --  may have a name like A.B
      --  From here on only after Prepare in Units:
      Lower           : Names.Name := Names.Nameless;
      Next, Next_Same : Integer := None;  --  in the same scope, and of the same name there
      Is_First        : Boolean := False;  --  of this name in its scope
      Is_Followed     : Boolean := False;  --  what it stands for is being looked for just now
   end record;
   package Symbol_Lists is new Growing (Symbol);

   type Scope is record
      Owner, Parent : Integer := None;
      A, B          : Integer := 0;
      Item          : Integer := None;  --  the generic unit whose formals it holds
      Is_Around     : Boolean := False;  --  which is the library unit
      First         : Integer := None;  --  symbol, after Prepare
      First_Use     : Integer := None;  --  the same
   end record;
   package Scope_Lists is new Growing (Scope);

   type Place is record  --  a clause, or a name at the end of a unit
      Of_What : Integer;  --  scope, item or symbol
      Tokens  : Token_Range;
      Next    : Integer := None;  --  use clause of the same scope, after Prepare
   end record;
   package Place_Lists is new Growing (Place);
   package Number_Lists is new Growing (Integer);

   type Declarations_Of_Unit is limited record
      Symbols         : Symbol_Lists.List;
      Scopes          : Scope_Lists.List;  --  the first one is that of the context clauses
      Uses            : Place_Lists.List;  --  with their scope
      Withs           : Place_Lists.List;  --  one for each name, with the item
      Ends            : Place_Lists.List;  --  the name behind end, with the symbol
      Matching        : Number_Lists.List;  --  of each opening parenthesis: the closing one, or the last token
      Scope_At        : Number_Lists.List;  --  the innermost scope of each token
      Main, Main_Item : Integer := None;  --  the unit
      Root            : Integer := None;  --  its scope
   end record;

   procedure Declare_All (T : Tree; U : in out Declarations_Of_Unit);  --  replaces what U held

   procedure Free (U : in out Declarations_Of_Unit);

end Model;
