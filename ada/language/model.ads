--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Names;
with Syntax;
use Syntax;

--  The declaration pass over one text: its scopes and symbols, independent of every other text. What names mean
--  across texts is worked out in Worlds.
--
--  Called by Language, for declare in src/ada/model.js, which makes objects of the answer, and by Units, which adds
--  the links that Worlds needs.
--
--  Symbols, scopes and items are numbers here, indexes of their lists; -1 is none. Tokens count from 0 and ranges
--  are First .. Last - 1. The text may be wrong or unfinished: what cannot be read as a declaration declares
--  nothing.
--
--  A scope is a range of tokens, not a declarative region of the Ada Reference Manual (8.1): a spec and its body are
--  two scopes, which Worlds joins. Visibility by order is left out too: a name is found ahead of its declaration.
package Model is

   None : constant := -1;

   --  Subprogram_Symbol also stands for entries, Object for named numbers, loop parameters, the index of an entry body
   --  and the names of exception handlers, Component for discriminants of types (those of tasks and protected units are
   --  Parameter), Label_Symbol for names of loops and blocks and for labels like <<Again>>. The page has a list of
   --  names in this order.
   type Symbol_Kinds is
     (Package_Symbol, Subprogram_Symbol, Task_Symbol, Protected_Symbol, Type_Symbol, Literal, Object, Parameter,
      Component, Exception_Symbol, Label_Symbol);

   --  Whether a unit or subprogram is written as a declaration or as a body. A null procedure or an expression function
   --  is In_Spec with Is_Complete, a stub In_Body. Instances and renamings of packages are Neither.
   type Sides is (Neither, In_Spec, In_Body);

   No_Range : constant Token_Range := (-1, -1);
   function Is_Set (R : Token_Range) return Boolean is (R.First >= 0);

   type Symbol is record
      Kind : Symbol_Kinds;
      Tok : Integer := None;  --  its name
      Scope : Integer := None;  --  where it is declared; none for a library unit

      --  In Tree.Items: its declaration, for a component that of the component. None for literals, parameters,
      --  discriminants, and names that Is_Loop marks unless they are of a for loop.
      Item : Integer := None;

      Side : Sides := Neither;

      --  Is_Private: declared in the private part of a package, task or protected unit.
      --  Is_Constant: also "in" parameters and all formal objects. Is_Loop: a loop parameter, the index of an
      --  entry body, the name in a quantified expression or an iterated association, those in a declare expression, and
      --  that in an exception handler, which also has Is_Handler.
      --  Is_Callback: a parameter in the profile of an access-to-subprogram type. Is_Formal: of a generic.
      Is_Private, Is_Generic, Is_Instance, Is_Function, Is_Entry, Is_Complete, Is_Abstract, Is_Subtype, Is_Constant,
      Is_Loop, Is_Handler, Is_Callback, Is_Formal : Boolean :=
        False;

      Has_Mode : Boolean := False;  --  declared like an object

      --  Mode: the words in, out, constant and aliased behind the colon, perhaps none.
      --  Subtype_Mark: of an object what stands between them and := or renames, constraints included; of a function
      --  what follows return.
      --  Init: behind :=. Definition: of a type, behind is; of a record only up to the word record.
      Mode, Subtype_Mark, Init, Definition : Token_Range;

      Target : Integer := None;  --  of an instance or the renaming of a package: where the name it stands for begins
      Profile_End : Integer := None;  --  the token behind the parameters, which is return for a function

      --  Perhaps without parameters. Also True for instances (not for formal packages) and renamings of packages,
      --  always without parameters.
      Has_Profile : Boolean := False;

      First_Parameter, Parameters : Natural := 0;  --  they follow each other among the symbols

      --  Of a parameter or a component: the subprogram or type. None for discriminants and for parameters of callback
      --  types and accept statements.
      Owner : Integer := None;

      Index : Integer := None;  --  among the parameters, from 0 on
      Of_Type : Integer := None;  --  of a literal: the symbol of its type
      Inside : Integer := None;  --  the scope of its own
      Has_Members : Boolean := False;  --  that scope can be selected from, as in Name.Member
      Formals : Integer := None;  --  the scope of the formals of a generic
      Has_Full : Boolean := False;  --  may have a name like A.B, which its item holds

      --  From here on only after Prepare in Units
      Lower           : Names.Name := Names.Nameless;
      Next, Next_Same : Integer := None;  --  in the same scope, and of the same name there
      Is_First        : Boolean := False;  --  of this name in its scope
      Is_Followed     : Boolean := False;  --  what it stands for is being looked for just now
   end record;
   package Symbol_Lists is new Growing (Symbol);

   type Scope is record
      --  The symbol whose Inside it is, and the scope around it. Owner is also set for the profile of a formal
      --  subprogram, whose Inside is None. It is None for the scopes of generic formals, statements, handlers,
      --  iterators, declare expressions and callback types.
      Owner, Parent : Integer := None;

      A, B          : Integer := 0;  --  its tokens are A .. B - 1
      Item          : Integer := None;  --  the generic unit whose formals it holds
      Is_Around     : Boolean := False;  --  which is the library unit: the scope around that unit's own
      First         : Integer := None;  --  symbol, after Prepare
      First_Use     : Integer := None;  --  the same
   end record;
   package Scope_Lists is new Growing (Scope);

   --  A clause, or a name at the end of a unit
   type Place is record
      Of_What : Integer;  --  scope, item or symbol
      Tokens  : Token_Range;  --  a whole use clause, one name of a with clause, the last part of a name behind end
      Next    : Integer := None;  --  use clause of the same scope, after Prepare
   end record;
   package Place_Lists is new Growing (Place);
   package Number_Lists is new Growing (Integer);

   type Declarations_Of_Unit is limited record
      Symbols         : Symbol_Lists.List;  --  within a scope in the order of the text
      Scopes          : Scope_Lists.List;  --  the first one is that of the context clauses
      Uses            : Place_Lists.List;  --  with their scope
      Withs           : Place_Lists.List;  --  one for each name, with the item
      Ends            : Place_Lists.List;  --  the name behind end, with the symbol
      Matching        : Number_Lists.List;  --  as Units.Close returns it
      Scope_At        : Number_Lists.List;  --  the innermost scope of each token
      Main, Main_Item : Integer := None;  --  the first unit of the text; others are left out
      Root            : Integer := None;  --  its scope, or 0 if it has none, like an instance
   end record;

   --  Replaces what U held. T is a tree that Syntax.Parse has filled, with or without errors. The fields that are
   --  "after Prepare" keep their defaults. U refers to tokens and items by number, so it is of use only together
   --  with T.
   procedure Declare_All (T : Tree; U : in out Declarations_Of_Unit);

   --  Gives its memory back; U is empty afterwards
   procedure Free (U : in out Declarations_Of_Unit);

end Model;
