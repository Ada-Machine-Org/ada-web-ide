--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Three-way merge of two versions of a text that come from the same base.
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package Storage.Merges is

   type Piece is record
      Conflict : Boolean := False;
      Text     : Unbounded_String;       --  what both sides agree on, if there is no conflict
      Ours     : Unbounded_String;
      Theirs   : Unbounded_String;
      Name     : Unbounded_String;       --  the declaration it is about; "" if that is not known
   end record;
   package Piece_Vectors is new Ada.Containers.Vectors (Positive, Piece);

   --  Changes to lines that touch each other are a conflict, as in Git.
   function By_Lines (Base, Ours, Theirs : String; Name : String := "") return Piece_Vectors.Vector;

   --  Declarations are compared by name, so changes to neighbours and additions at the same place do not disturb each other.
   --  Inside one declaration, and where a text cannot be cut into declarations, lines decide.
   function By_Declarations (Base, Ours, Theirs : String) return Piece_Vectors.Vector;

end Storage.Merges;
