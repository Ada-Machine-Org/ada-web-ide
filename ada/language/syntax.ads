--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The parser. It does not build a full expression tree: it recognises the nesting that layout and navigation need,
--  which is declarations, statements and the blocks that contain them. Everything between is a flat range of tokens.

with Growing;
with Tokens;

package Syntax is

   type Item_Kinds is
     (Error, Label, Plain, Rep, Formal,
      Package_Spec, Package_Body, Renaming, Instance, Stub, Subprogram, Subprogram_Body, Entry_Spec, Entry_Body,
      Task_Unit, Task_Body, Protected_Unit, Protected_Body,
      Type_Decl, Subtype_Decl, Variant, With_Clause, Use_Clause, Pragma_Item,
      Return_Stmt, Null_Stmt, Exit_Stmt, Goto_Stmt, Raise_Stmt, Delay_Stmt, Requeue_Stmt, Abort_Stmt, Terminate_Stmt,
      If_Stmt, Case_Stmt, Loop_Stmt, While_Stmt, For_Stmt, Block_Stmt, Accept_Stmt, Select_Stmt);

   type Token_Range is record                      --  First .. Last - 1; nothing if First < 0
      First, Last : Integer := -1;
   end record;

   type Roles is (No_Role, Declarations, Private_Part, Statements, Formals);

   --  A part of an item: a line, or items below it. Parts, and items in a part, are linked lists; 0 ends them.
   type Part is record
      Is_List   : Boolean := False;
      Line      : Token_Range;
      First     : Natural := 0;                    --  of the items
      Role      : Roles := No_Role;
      Indent    : Natural := 0;
      Is_Arm    : Boolean := False;                --  when ... =>
      Closes    : Boolean := False;                --  end ...;
      End_Name  : Token_Range;
      Next      : Natural := 0;
   end record;
   package Part_Lists is new Growing (Part);

   type Item is record
      Kind       : Item_Kinds := Error;
      A, B       : Integer := 0;                   --  its tokens are A .. B - 1
      Start      : Integer := -1;                  --  where it begins if that is ahead of A: at generic or separate
      Label      : Integer := -1;
      Name       : Token_Range;
      What       : Integer := -1;                  --  the token that says what it is: procedure, function, task, ...
      Is_Generic, Is_Complete, Is_Renaming, Is_Type, Is_Concurrent : Boolean := False;
      Generic_At : Integer := -1;
      Is_At, Begin_At, End_At : Integer := -1;     --  of a body
      Head       : Token_Range;                    --  of a loop
      Parts, Last_Part : Natural := 0;
      Next       : Natural := 0;
   end record;
   package Item_Lists is new Growing (Item);

   type Tree is limited record
      Source : Tokens.Source;
      Items  : Item_Lists.List;                    --  the first one is not used, so that 0 means none
      Parts  : Part_Lists.List;
      First  : Natural := 0;                       --  the units of the text
   end record;
   type Tree_Access is access Tree;

   procedure Parse (T : in out Tree);              --  what Source holds

end Syntax;
