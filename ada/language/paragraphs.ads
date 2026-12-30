--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Tokens;
use Tokens;

--  The prose of comments for the formatter: its words, and which of them belong to one paragraph. Layout prints them.
--
--  Places are as in Tokens: bytes from 0 on, and UTF-16 units.
--
--  SPARK: proved is that there are no run-time errors if the preconditions hold, also for invalid UTF-8. Layout is not
--  proved, so they are checked at run time.
package Paragraphs with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   --  Is_Mark: it starts an item of a list, so it may never begin a line by accident. These are - * + and U+2022, and
   --  one or two letters or digits with a point or parenthesis behind them, as in 1. or (a)
   type Word is record
      From, To, At_Unit, Length : Natural;
      Is_Mark                   : Boolean;
   end record;
   package Word_Lists is new Growing (Word);

   type Paragraph is record
      First, Last : Natural;  --  words First .. Last - 1; none if it keeps its text
      Comment     : Natural;  --  the first one it is made of
      Blank       : Boolean;  --  after an empty line
   end record;
   package Paragraph_Lists is new Growing (Paragraph);

   type Prose is limited record
      Words : Word_Lists.List;
      List  : Paragraph_Lists.List;
   end record;

   function Is_Valid (P : Prose) return Boolean is
     (Word_Lists.Is_Valid (P.Words) and then Paragraph_Lists.Is_Valid (P.List));

   --  Comments of S that lie in its text, each behind the one before it
   function Are_Comments (S : Source; L : Slice) return Boolean is
     (Comment_Lists.Is_Valid (S.Comments)
        and then S.Text /= null
        and then S.Text'First = 1
        and then S.Text'Last <= Max_Length
        and then L.First <= L.Last
        and then L.Last <= S.Comments.Count
        and then S.Comments.Count <= S.Text'Length
        and then (for all I in L.First .. L.Last - 1 =>
                    S.Comments.Data (I).To <= S.Text'Last
                      and then S.Comments.Data (I).From <= S.Comments.Data (I).To - 2
                      and then S.Comments.Data (I).At_Unit <= 2 * S.Comments.Data (I).From
                      and then (I = L.First or else S.Comments.Data (I - 1).To <= S.Comments.Data (I).From)));

   --  Splits comments L into words, and joins lines of prose. A paragraph ends ahead of an empty line, a verbatim
   --  comment, and a line that begins with the mark of a list. Replaces what Result held.
   procedure Read (S : Source; L : Slice; Result : in out Prose)
   with
     Always_Terminates,
     Pre  => Are_Comments (S, L) and then Is_Valid (Result),
     Post =>
       Is_Valid (Result)
         and then Result.List.Count <= L.Last - L.First
         and then (if L.First < L.Last then Result.List.Count > 0)
         and then (for all I in 0 .. Result.List.Count - 1 =>
                     Result.List.Data (I).First <= Result.List.Data (I).Last
                       and then Result.List.Data (I).Last <= Result.Words.Count
                       and then Result.List.Data (I).Comment in L.First .. L.Last - 1);

end Paragraphs;
