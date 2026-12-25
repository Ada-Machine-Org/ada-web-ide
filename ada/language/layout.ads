--  SPDX-License-Identifier: AGPL-3.0-or-later

--  The formatter. It never changes what the program says: it only decides the white
--  space between tokens, the case of keywords and where a paragraph of a comment wraps.
--  Its result is a list of small edits rather than a new text, so that cursor,
--  selection and history of the editor survive every change of the width.

with Growing;
with Syntax;

package Layout is

   Canonical_Width : constant := 79;

   --  Replaces the bytes From .. To - 1 by the Length characters of Inserted that start
   --  at Text
   type Edit is record
      From, To           : Natural;
      From_Unit, To_Unit : Natural;
      Text, Length       : Natural;
   end record;
   package Edit_Lists is new Growing (Edit);
   package Character_Lists is new Growing (Character);

   type Edits is limited record
      List     : Edit_Lists.List;
      Inserted : Character_Lists.List;
   end record;

   function Can_Format (T : Syntax.Tree) return Boolean is (T.Source.Problems.Count = 0);  --  no syntax error

   --  Lays the text out for Width columns. White space around the position Keep, in
   --  UTF-16 units, is left alone; -1 is none.
   procedure Format (T : in out Syntax.Tree; Width : Integer; Keep : Integer; Result : in out Edits)
     with Pre => Can_Format (T);

end Layout;
