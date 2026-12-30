--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

--  Three-way merge of two versions of a text that come from the same base: what only one side changed is taken from
--  that side, and what both changed differently is a conflict. Called by the body of Storage for its call "merge".
--  Only LF ends a line; a CR before it belongs to the line, so all three texts should have the same line ends.
package Storage.Merges is

   --  Part of a merged text. Ours and Theirs count only in a conflict; "" there means that this side has removed it, or
   --  never had it.
   type Piece is record
      Conflict : Boolean := False;
      Text     : Unbounded_String;       --  what both sides agree on, if there is no conflict
      Ours     : Unbounded_String;
      Theirs   : Unbounded_String;
      Name     : Unbounded_String;       --  the declaration it is about; "" if that is not known
   end record;

   --  The merged text is the pieces one after the other, with Ours or Theirs in place of each conflict.
   package Piece_Vectors is new Ada.Containers.Vectors (Positive, Piece);

   --  Changes to lines that touch each other are a conflict, as in Git. Name goes into each conflict.
   function By_Lines (Base, Ours, Theirs : String; Name : String := "") return Piece_Vectors.Vector;

   --  Declarations are compared by name, so changes to neighbours and additions at the same place do not disturb each
   --  other. Inside one declaration, and where a text cannot be cut into declarations, lines decide.
   function By_Declarations (Base, Ours, Theirs : String) return Piece_Vectors.Vector;

end Storage.Merges;
