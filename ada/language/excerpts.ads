--  SPDX-License-Identifier: AGPL-3.0-or-later

with Layout;
with Model;
with Syntax;

package Excerpts is
   --  The declaration of one symbol as a text of its own, laid out for a width: what the page shows when the mouse
   --  rests on a name. Called by Language, for declaration in src/ada/model.js.
   --
   --  Most declarations cannot be cut out of their text as they are. One of several names in `A, B : T`, a parameter,
   --  a component, a literal or the head of a body is not a text that Syntax accepts, and of a package only the name
   --  is wanted. So the tokens that say what the symbol is are copied, with the comments between them, into a small
   --  text. That one is parsed and laid out by Layout like any other. If the parser does not accept it, it is laid out
   --  as one line in the sense of Syntax.Part, which may still be broken where it is too long.

   type Excerpt is limited record
      Text   : Layout.Character_Lists.List;  --  in UTF-8, without a line feed at the end
      Origin : Model.Number_Lists.List;
      --  For each token of Text the token of the declaration's text it was copied from, or Model.None for a colon that
      --  was added. Empty if Text has fewer tokens than were copied, which should not happen.
   end record;

   procedure Declaration_Of
     (T : Syntax.Tree; U : Model.Declarations_Of_Unit; S : Natural; Width : Integer; Result : in out Excerpt)
     with Pre => S < U.Symbols.Count;
   --  Replaces what Result held. U must come from T. Syntax errors in T do no harm: what cannot be laid out is copied
   --  with the white space it has. Width as in Layout.Format.
   --
   --  What is shown, by kind:
   --    subprograms, entries   the whole declaration with its formals and aspects; of a body the part ahead of `is`
   --    packages               instances and renamings whole, others up to the name, with the formals of a generic
   --    tasks, protected       the whole declaration without its private part; of a body the name
   --    types                  the whole declaration, also of a record
   --    literals               the literal and the name of its type
   --    objects, parameters, components, exceptions   the declaration as if it had only this name
   --    loop parameters, names of handlers, blocks and loops, labels   the words that introduce them

end Excerpts;
