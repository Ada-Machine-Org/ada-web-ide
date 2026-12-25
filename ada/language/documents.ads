--  SPDX-License-Identifier: AGPL-3.0-or-later
--  A layout document: pieces of text, the places where a line may break, and groups that are either broken or kept on one line.
--  Whatever the layout asks about a node is computed when it is made, so that laying out takes one pass.

with Growing;

package Documents is

   type Kinds is
     (Sequence,                                    --  one after the other
      Space, Line, Atom, Notes, Padding,           --  a blank, a possible line break, a token, comments, blanks that line things up
      Indent, Align,                               --  what is broken inside is indented, or stands below its beginning
      Group,                                       --  fits on the line, or breaks at all its lines
      Fill,                                        --  a list that puts as much as fits on each line
      Either);                                     --  the second part if the first fits, else the third

   subtype Node is Natural;                        --  Nothing is an empty sequence
   type Node_List is array (Positive range <>) of Node;
   Nothing : constant Node := 0;

   Endless : constant := 10 ** 9;                  --  a width that never fits

   --  The width up to the next possible line break, and whether there is one
   type Reach is record
      Width : Natural := 0;
      Stops : Boolean := False;
   end record;

   type Description is record
      Kind      : Kinds := Sequence;
      A, B      : Natural := 0;                    --  parts of a list: Parts (A .. B - 1); comments: likewise; a token; a number of blanks
      By        : Natural := 0;                    --  how far to indent
      Is_Hard, Is_Blank, Is_Own, Always : Boolean := False;     --  a line: hard, empty; comments: on their own line; padding: also in one line
      Broken    : Boolean := False;                --  cannot stand on one line
      Ends_In_Comment, Is_Solid, Can_Break : Boolean := False;
      Width     : Natural := 0;                    --  on one line, or Endless
      Inner     : Natural := 0;                    --  the same of its parts, which does not count Broken
      First     : Reach;                           --  of a group that is kept on one line
      When_Broken, When_Flat : Reach;              --  depending on what is around it
   end record;
   package Descriptions is new Growing (Description);
   package Part_Lists is new Growing (Node);

   Nodes : Descriptions.List;                      --  of the text that is laid out just now
   Parts : Part_Lists.List;

   procedure Reset;

   function Add (X, Y : Natural) return Natural is (Natural'Min (Endless, X + Y)) with Inline;

   function Hard_Line return Node;
   function Blank_Line return Node;                --  an empty line and a new one
   function May_Break return Node;                 --  a blank or a new line
   function Blank return Node;
   function Token (K, Length : Natural) return Node;
   function Comments (First, Last : Natural; Own : Boolean) return Node;
   function Pad (N : Natural; Always : Boolean := False) return Node;

   function "&" (L, R : Node) return Node;
   function List (L : Node_List) return Node;
   function Indented (By : Natural; Inside : Node) return Node;
   function Aligned (Inside : Node) return Node;
   function Grouped (Inside : Node) return Node;
   function Choice (Head, Together, Apart : Node; Broken : Boolean) return Node;

   --  Lists of any length are collected first. Collections may be nested.
   function Mark return Natural;
   procedure Collect (N : Node);
   function Collected (From : Natural) return Node;                --  a sequence
   function Filled (From : Natural) return Node;

end Documents;
