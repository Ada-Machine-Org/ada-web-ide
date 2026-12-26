--  SPDX-License-Identifier: AGPL-3.0-or-later

with Growing;
with Syntax;

--  The formatter. It never changes what the program says: it only decides the white space between tokens, the case of
--  keywords and where a paragraph of a comment wraps. The call format of Language uses it, for src/ada/format.js.
--  Its result is a list of small edits rather than a new text, so that cursor, selection and history of the editor
--  survive every change of the width.
--
--  First the syntax tree becomes a document (package Documents), which says where lines may break and what belongs
--  together. Then the document is printed for the width, and what differs from the text becomes an edit.
package Layout is

   Canonical_Width : constant := 79;
   --  Text is stored in this layout, whatever the width of the view. src/ada/format.js has the same constant and
   --  passes the width with each call; no Ada unit reads this one.

   --  Replaces the bytes From .. To - 1 by the Length characters of Inserted that start at Text.
   --  All count from 0, and From_Unit and To_Unit are From and To in UTF-16 units. From = To if something is only
   --  inserted.
   type Edit is record
      From, To           : Natural;
      From_Unit, To_Unit : Natural;
      Text, Length       : Natural;
   end record;
   package Edit_Lists is new Growing (Edit);
   package Character_Lists is new Growing (Character);

   --  The edits are in the order of the text and do not overlap; all positions are those of the text as it was. What is
   --  inserted is ASCII: line feeds, blanks, dashes and keywords.
   type Edits is limited record
      List     : Edit_Lists.List;
      Inserted : Character_Lists.List;
   end record;

   function Can_Format (T : Syntax.Tree) return Boolean is (T.Source.Problems.Count = 0);  --  no syntax error
   --  T must come from Syntax.Parse; after Tokens.Read alone there are no problems of the parser yet.

   --  Lays the text out for Width columns. White space around the position Keep, in UTF-16 units, is left alone; -1 is
   --  none.
   procedure Format (T : in out Syntax.Tree; Width : Integer; Keep : Integer; Result : in out Edits)
     with Pre => Can_Format (T);
   --  Replaces what Result held; no edits if the text is laid out already. T stays as it is.
   --  Width counts UTF-16 units; less than 24 is taken for 24. Tokens are never broken, so lines can be longer.
   --  Keep is the cursor of somebody who is typing: the white space between two tokens or words that holds it stays if
   --  there is a line break in it. White space within a line is laid out all the same, and so is the one that ends at
   --  Keep.
   --  The precondition is not checked at run time; Language asks Can_Format first.

end Layout;
