--  SPDX-License-Identifier: AGPL-3.0-or-later

with Growing;

--  A layout document: pieces of text, the places where a line may break, and groups that are either broken or kept on
--  one line. The body of Layout builds one from a syntax tree and then prints it.
--
--  A document is a tree of nodes, built from the leaves up. Whatever the layout asks about a node is computed when it
--  is made, so that laying out takes one pass. A node does not hold text, only the indexes of tokens and comments in
--  the Source that is laid out, and their widths. A node may stand in several places.
--
--  For example, the expression X + Y becomes
--
--     Group (X, Indent (2, Line, +, Space, Y))
--
--  It stays on one line if it fits there, together with what follows it up to the next possible break. Otherwise the
--  Line in it breaks, and + begins a new line that is indented by two more columns.
--
--  There is only one document at a time, in the variables Nodes and Parts. Reset starts it and makes all earlier nodes
--  invalid; it has to be called before anything else here.
--  All widths are in columns, which are UTF-16 units.
package Documents is

   type Kinds is
     (Sequence,  --  one after the other
      Space, Line, Atom, Notes, Padding,
              --  a blank, a possible line break, a token, comments, blanks that line
              --  things up
      Indent, Align,  --  what is broken inside is indented, or stands below its beginning
      Group,  --  fits on the line, or breaks at all its lines
      Fill,  --  a list that puts as much as fits on each line
      Either);  --  the second part if the first fits, else the third
   --  A Line that is not hard breaks if the innermost Group around it is broken, or if there is none. Directly in a
   --  part of a Fill it never does.

   subtype Node is Natural;  --  Nothing is an empty sequence
   type Node_List is array (Positive range <>) of Node;
   Nothing : constant Node := 0;

   Endless : constant := 10**9;  --  a width that never fits

   --  The width up to the next possible line break, and whether there is one. Without one, Width is that of the whole
   --  node, and what follows it has to be added.
   type Reach is record
      Width : Natural := 0;
      Stops : Boolean := False;
   end record;

   type Description is record
      Kind : Kinds := Sequence;
      A, B : Natural := 0;  --  parts of a list: Parts (A .. B - 1); comments: likewise; a token; a number of blanks
      By : Natural := 0;  --  how far to indent
      Is_Hard, Is_Blank, Is_Own, Always : Boolean := False;
              --  a line: hard, empty; comments: on their own line; padding: also in one
              --  line
      Broken : Boolean := False;  --  cannot stand on one line
      --  Because of a hard line, of comments on their own line, or of a comment with something behind it: a comment
      --  ends its line. One that merely ends the node does not count.
      Ends_In_Comment, Is_Solid, Can_Break : Boolean := False;
      --  Is_Solid: has a token or a comment in it; Can_Break: has a Line in it
      Width : Natural := 0;  --  on one line, or Endless
      Inner : Natural := 0;  --  the same of its parts, which does not count Broken
      First : Reach;  --  of a group that is kept on one line
      --  Up to the first Line or comment in it, however deep; the gaps of a Fill do not count as Lines here. A group
      --  that is not Broken reports this to what stands ahead of it: it will be decided later whether it breaks, and
      --  if it does, only this much has to fit.
      When_Broken, When_Flat : Reach;  --  depending on what is around it
      --  The reach if the group around the node is broken, and if it is not
   end record;
   package Descriptions is new Growing (Description);
   package Part_Lists is new Growing (Node);

   Nodes : Descriptions.List;  --  of the text that is laid out just now
   Parts : Part_Lists.List;

   procedure Reset;
   --  Empties the document and makes the nodes that every document needs

   function Add (X, Y : Natural) return Natural is (Natural'Min (Endless, X + Y)) with Inline;
   --  The sum of two widths of at most Endless

   function Hard_Line return Node;
   function Blank_Line return Node;  --  an empty line and a new one
   function May_Break return Node;  --  a blank or a new line
   function Blank return Node;
   function Token (K, Length : Natural) return Node;
   --  Token K of the text, Length columns wide

   function Comments (First, Last : Natural; Own : Boolean) return Node;
   --  Comments First .. Last - 1 of the text. Own: on lines of their own; otherwise they follow what stands ahead of
   --  them, and do not count for the width of the line.

   function Pad (N : Natural; Always : Boolean := False) return Node;
   --  N blanks, but without Always only if the group around them is broken

   function "&" (L, R : Node) return Node;
   function List (L : Node_List) return Node;
   --  One after the other, with nothing between them

   function Indented (By : Natural; Inside : Node) return Node;
   --  Lines that break in Inside begin By columns further to the right.

   function Aligned (Inside : Node) return Node;
   --  Lines that break in Inside begin in the column where Inside begins.

   function Grouped (Inside : Node) return Node;
   function Choice (Head, Together, Apart : Node; Broken : Boolean) return Node;
   --  Together if Head fits on the current line, else Apart. Head itself is not printed; it is what must not be torn
   --  apart. For what is around it, the choice has the width of Together. Broken says whether it cannot stand on one
   --  line.

   --  Lists of any length are collected first. Collections may be nested.
   --  Use: M := Mark; Collect (each part); Collected (M) or Filled (M). The last one takes all that was collected since
   --  Mark, so every inner collection must be finished before the outer one goes on.
   function Mark return Natural;
   procedure Collect (N : Node);
   function Collected (From : Natural) return Node;  --  a sequence
   function Filled (From : Natural) return Node;
   --  A Fill, which puts a blank or a new line between the parts by itself

end Documents;
