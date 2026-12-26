--  SPDX-License-Identifier: AGPL-3.0-or-later

with Growing;
with JSON;
with Model;
with Syntax;
with Tokens;

package Output is
   --  What goes back to the page: 32-bit integers in a row. Language and World_Calls put them; the class Reader of
   --  src/ada/syntax.js, declare and World in src/ada/model.js, and src/ada/format.js read them in the same order.
   --  The formats below are those of lex, parse and declare. For format see Language, for worlds see World_Calls.
   --
   --  Positions in the text are UTF-16 units from 0 on, "to" being the one behind the last. Everything else that is
   --  referred to is a number from 0 on in the order in which it was sent: tokens, items, scopes, symbols. A range of
   --  tokens is two numbers, First and Last of Syntax.Token_Range. -1 is none.
   --  Kinds and roles are sent as 'Pos, for which the page has lists of names: a new literal in Tokens.Kinds,
   --  Syntax.Item_Kinds, Syntax.Roles or Model.Symbol_Kinds needs one there, at the same place.
   --
   --  In the formats below, [x] is a list: how many, then each; (x) is only there if its flag is set.

   package Integer_Lists is new Growing (Integer);

   Numbers : Integer_Lists.List;
   --  What has been put since the last Send. Send empties it, and Language does before each call.

   procedure Put (N : Integer) with Inline;

   procedure Put (S : Tokens.Source);  --  comments, tokens, tail
   --  [from, to, column, flags] of the comments: 1 Verbatim, 2 Blank, 4 Own.
   --  [from, to, column, flags + 4 * kind, comments before it, comments behind it] of the tokens: 1 Blank, 2 Gap_Blank.
   --  The comments left over after the last token are the tail.

   procedure Put (T : Syntax.Tree);  --  the same and the items
   --  The items as a list; an item is numbered by its place in this answer, before those inside it.
   --    item: kind, flags, A, B, (Generic_At), (Start), (Name), What, (Is_At, Begin_At, End_At), (Head), [part]
   --          flags: 1 Is_Generic, with Generic_At, 2 Is_Complete, 4 Is_Renaming, 8 Is_Type, 16 Start,
   --          32 has a label, 64 Name, 128 Is_At and the two behind it, 256 Head, 512 Is_Concurrent
   --    part: flags + 8 * role, Indent, then [item] or Line, (End_Name)
   --          flags: 1 list of items, 2 Is_Arm, 4 Closes, with End_Name

   procedure Put (U : Model.Declarations_Of_Unit);  --  after the tree they belong to
   --  U must come from the tree that was put last, whose numbers of the items are still known. Nothing may follow,
   --  because the last list has no length:
   --    [Owner, Parent, A, B, Item, Is_Around] of the scopes, [symbol],
   --    [scope, range] of the use clauses, [item, range] of the with clauses, [symbol, range] of the names behind end,
   --    Main, Main_Item, Root, and up to the end the scope of each run of tokens with the token behind the run
   --    symbol: kind, flags, Tok, Scope, Item, Target, Owner, Index, Of_Type, Inside, Formals, (Mode),
   --            (First_Parameter, Parameters), (Subtype_Mark), (Init), (Definition), (Profile_End)
   --            flags: bits 0 to 12 Is_Private to Is_Formal in the order of Model.Symbol, 13 Mode, 14 parameters,
   --            15 Subtype_Mark, 16 Init, 17 Definition, 18 Has_Members, 19 Has_Full, 20 Profile_End, from 21 on Side

   procedure Send;  --  gives Numbers to the page and empties it
   --  As the bytes of the answer (Bridge.Answer), four for each, lowest first

   function Problems (S : Tokens.Source) return JSON.Value;
           --  [[from, to, message, after], ...], after only from the parser
           --  The syntax errors of S, positions in UTF-16 units. after is true if something is missing behind the
           --  place.

end Output;
