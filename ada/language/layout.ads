--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Syntax;
with Text_Edits;

--  The formatter. It never changes what the program says: it only decides the white space between tokens, the case of
--  keywords and where a paragraph of a comment wraps. The call format of Language uses it, for src/ada/format.js.
--  Its result is a list of small edits rather than a new text, so that cursor, selection and history of the editor
--  survive every change of the width.
--
--  First the syntax tree becomes a document (package Documents), which says where lines may break and what belongs
--  together. Then the document is printed for the width, and what differs from the text becomes an edit.
--
--  All that reads the bytes of the text or writes edits is in Paragraphs and Text_Edits, which are proved. This package
--  and Documents are not, and keep their run-time checks.
package Layout is

   --  Text is stored in this layout, whatever the width of the view. src/ada/format.js has the same constant and
   --  passes the width with each call; no Ada unit reads this one.
   Canonical_Width : constant := 79;

   --  The result, with names that are shorter for those who use it
   package Edit_Lists renames Text_Edits.Edit_Lists;
   package Character_Lists renames Text_Edits.Character_Lists;
   subtype Edit is Text_Edits.Edit;
   subtype Edits is Text_Edits.Edits;

   --  No syntax error. T must come from Syntax.Parse; after Tokens.Read alone there are no problems of the parser yet.
   function Can_Format (T : Syntax.Tree) return Boolean is (T.Source.Problems.Count = 0);

   --  Lays the text out for Width columns. White space around the position Keep, in UTF-16 units, is left alone; -1 is
   --  none.
   --  Replaces what Result held; no edits if the text is laid out already. T stays as it is.
   --  No edits either if they would lose a token or a comment or write one twice, which some texts lead to that the
   --  parser takes although they are not Ada.
   --  Width counts UTF-16 units; less than 24 is taken for 24. Tokens are never broken, so lines can be longer.
   --  Keep is the cursor of somebody who is typing: the white space between two tokens or words that holds it stays if
   --  there is a line break in it. White space within a line is laid out all the same, and so is the one that ends at
   --  Keep.
   --  The precondition is not checked at run time; Language asks Can_Format first.
   procedure Format (T : in out Syntax.Tree; Width : Integer; Keep : Integer; Result : in out Edits)
     with Pre => Can_Format (T);

end Layout;
