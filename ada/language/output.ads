--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What goes back to the page: 32-bit integers in a row, which src/ada/syntax.js and its neighbours read. All positions are UTF-16.

with Growing;
with JSON;
with Model;
with Syntax;
with Tokens;

package Output is

   package Integer_Lists is new Growing (Integer);

   Numbers : Integer_Lists.List;

   procedure Put (N : Integer) with Inline;
   procedure Put (S : Tokens.Source);             --  comments, tokens, tail
   procedure Put (T : Syntax.Tree);               --  the same and the items
   procedure Put (U : Model.Declarations_Of_Unit);          --  after the tree they belong to

   procedure Send;                                --  gives Numbers to the page and empties it

   function Problems (S : Tokens.Source) return JSON.Value;      --  [[from, to, message, after], ...], after only from the parser

end Output;
