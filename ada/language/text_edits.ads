--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Tokens;
use Tokens;

--  The edits of the formatter: how a text differs from its layout. Layout decides what stands where; this package
--  compares that with the text and writes down the differences.
--
--  Places count bytes and UTF-16 units from 0 on, as in Tokens. A text begins at index 1.
--
--  SPARK: proved is that there are no run-time errors if the preconditions hold. Layout is not proved, so they are
--  checked at run time.
package Text_Edits with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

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

   function Is_Valid (E : Edits) return Boolean is
     (Edit_Lists.Is_Valid (E.List) and then Character_Lists.Is_Valid (E.Inserted));

   type Place is record
      Byte, Unit : Natural := 0;
   end record;

   --  White space: line breaks, then blanks, then perhaps the start of a comment line, which is two dashes and two
   --  blanks
   type White_Space is record
      Breaks, Blanks : Natural := 0;
      Dashes         : Boolean := False;
   end record;
   Most_Breaks : constant := 2;

   --  Is there room for one more edit that inserts N characters?
   function Has_Room (E : Edits; N : Natural) return Boolean is
     (E.List.Count < Edit_Lists.Max_Count and then N <= Character_Lists.Max_Count - E.Inserted.Count);

   --  Replaces the white space from From to To, and the dashes of a comment line in it, by Wanted; not if it is the
   --  same, or if it holds Keep (in units, -1 is none) and a line break
   procedure Replace_White_Space
     (Text : String; From, To : Place; Wanted : White_Space; Keep : Integer; Result : in out Edits)
   with
     Always_Terminates,
     Pre  =>
       Text'First = 1
         and then Text'Length <= Max_Length
         and then From.Byte <= To.Byte
         and then To.Byte <= Text'Length
         and then Wanted.Breaks <= Most_Breaks
         and then Wanted.Blanks <= Character_Lists.Max_Count
         and then Is_Valid (Result)
         and then Has_Room (Result, Wanted.Breaks + Wanted.Blanks + 4),
     Post => Is_Valid (Result);

   --  Writes what stands from From to To as the keyword W, in lower case, unless it is written so already
   procedure Replace_Keyword (Text : String; From, To : Place; W : Keywords; Result : in out Edits)
   with
     Always_Terminates,
     Pre  =>
       Text'First = 1
         and then Text'Length <= Max_Length
         and then From.Byte <= To.Byte
         and then To.Byte <= Text'Length
         and then Is_Valid (Result)
         and then Has_Room (Result, 12),
     Post => Is_Valid (Result);

end Text_Edits;
