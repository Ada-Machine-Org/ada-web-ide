--  SPDX-License-Identifier: AGPL-3.0-or-later

with Growing;
with Tokens;

--  The parser. It does not build a full expression tree: it recognises the nesting that layout and navigation need,
--  which is declarations, statements and the blocks that contain them. Everything between is a flat range of tokens.
--  Language and Units call it after Tokens.Read; Layout, Model, Units, Worlds and Output read its tree.
--
--  A tree consists of items, each a declaration, a clause, a pragma or a statement. An item consists of parts, in the
--  order of the text: lines, which are ranges of tokens, and lists of the items between them. For example
--
--     if A then        a line
--        B;            a list with one item, whose only part is a line
--     else             a line
--        C;            a list
--     end if;          a line that closes
--
--  The lines and lists of an item cover its tokens without a gap, and so the items of a tree all tokens of the text.
--  Items and parts are numbers: indexes into the lists of the tree, where 0 means none. Tokens are indexes into the
--  list of the Source, where a number below 0 means none.
--
--  Not everything that is accepted is correct Ada: names, types and what may stand where are only checked as far as
--  the nesting needs it.
package Syntax is

   --  Some of these need a word:
   --    Error            tokens that were skipped because of a syntax error
   --    Label            <<A>>; the statement behind it is an item of its own
   --    Plain            objects, numbers, exceptions, components and formal objects; assignments and calls; use
   --                     clauses and pragmas between formals
   --    Rep              `for ... use`
   --    Formal           a generic formal that begins with `type` or `with`
   --    Renaming         of a package; other renamings are Plain, or a Subprogram with Is_Renaming
   --    Stub             `is separate`, of any kind of body
   --    Subprogram       without a body of its own: a declaration, renaming, expression function, or a null or
   --                     abstract one
   --    Task_Unit, Protected_Unit   declarations of single ones and of types
   --    Variant          the variant part of a record, from `case` to `end case`
   --  src/ada/syntax.js has the same order.
   type Item_Kinds is
     (Error, Label, Plain, Rep, Formal, Package_Spec, Package_Body, Renaming, Instance, Stub, Subprogram,
      Subprogram_Body, Entry_Spec, Entry_Body, Task_Unit, Task_Body, Protected_Unit, Protected_Body, Type_Decl,
      Subtype_Decl, Variant, With_Clause, Use_Clause, Pragma_Item, Return_Stmt, Null_Stmt, Exit_Stmt, Goto_Stmt,
      Raise_Stmt, Delay_Stmt, Requeue_Stmt, Abort_Stmt, Terminate_Stmt, If_Stmt, Case_Stmt, Loop_Stmt, While_Stmt,
      For_Stmt, Block_Stmt, Accept_Stmt, Select_Stmt);

   --  First .. Last - 1; nothing if First < 0
   type Token_Range is record
      First, Last : Integer := -1;
   end record;

   --  What a list is for. Only lists of units, bodies, blocks and generics have a role, others are No_Role.
   type Roles is (No_Role, Declarations, Private_Part, Statements, Formals);

   --  A part of an item: a line, or items below it. Parts, and items in a part, are linked lists; 0 ends them.
   type Part is record
      Is_List  : Boolean := False;
      Line     : Token_Range;
      First    : Natural := 0;  --  of the items; 0 in an empty list, such as that of a body without declarations
      Role     : Roles := No_Role;
      Indent   : Natural := 0;  --  in levels, below the item
      Is_Arm   : Boolean := False;  --  when ... =>
      Closes   : Boolean := False;  --  end ...;
      End_Name : Token_Range;  --  the name behind that end, if there is one
      Next     : Natural := 0;
   end record;
   package Part_Lists is new Growing (Part);

   type Item is record
      Kind : Item_Kinds := Error;
      A, B : Integer := 0;  --  its tokens are A .. B - 1

      --  Where it begins if that is at generic or separate: ahead of A then, which is the first token behind the
      --  formals or behind `separate (...)`. Only in `private generic` both are the word private.
      Start : Integer := -1;

      Label : Integer := -1;  --  the name of a loop or block, which is also its first token
      Name : Token_Range;  --  of a package, subprogram, task or protected unit: A.B.C

      --  The token that says what it is: procedure, function, task, ... Not set for packages with a specification or
      --  body of their own, and for items without Name
      What : Integer := -1;

      --  Is_Complete: a subprogram that needs no body, `is null` or `is (expression)`
      --  Is_Renaming: of a subprogram
      --  Is_Type: a task or protected type, not a single one
      --  Is_Concurrent: a task or protected unit, its body or stub
      Is_Generic, Is_Complete, Is_Renaming, Is_Type, Is_Concurrent : Boolean := False;

      Generic_At : Integer := -1;  --  the word generic

      --  The words is, begin and end of the body of a subprogram, task or entry
      Is_At, Begin_At, End_At : Integer := -1;

      --  Of a loop: from its label, if it has one, up to and including the word loop
      Head : Token_Range;

      Parts, Last_Part : Natural := 0;  --  the first and the last one
      Next : Natural := 0;  --  item of the same list
   end record;
   package Item_Lists is new Growing (Item);

   type Tree is limited record
      Source : Tokens.Source;
      Items  : Item_Lists.List;  --  the first one is not used, so that 0 means none
      Parts  : Part_Lists.List;

      --  The units of the text: the first item on the outermost level, context clauses included; 0 if the text has no
      --  tokens
      First  : Natural := 0;
   end record;

   --  Parses what Source holds. Tokens.Read must have filled Source; Items, Parts and First are replaced.
   --  Any text gets a tree. Syntax errors go to Source.Problems, behind those of the lexer, and then all are sorted by
   --  place. The text is one that can be laid out only if the list is empty afterwards. What Parse adds
   --  stays there, so parsing once more needs another Tokens.Read first.
   procedure Parse (T : in out Tree);

   --  Also frees Source. T must not be used afterwards.
   procedure Free (T : in out Tree);

end Syntax;
