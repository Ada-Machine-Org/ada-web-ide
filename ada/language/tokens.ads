--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
with Growing;

--  The lexer: Ada text to tokens, each with the comments around it. Language and Units call Read; Syntax, Layout,
--  Model and Worlds work on what it leaves in a Source.
--
--  Texts are UTF-8. Offsets into them, tokens and comments count from 0. The page counts UTF-16 units, so every place
--  has both. A Source keeps its own copy of the text, whose first character is Text (1): the bytes From .. To - 1 are
--  Text (From + 1 .. To).
--
--  Lexical elements are those of RM 2.2 to 2.7 and 2.9 with some liberties, because the text may be half typed and GNAT
--  has the last word:
--    - Every character from U+00C0 on counts as a letter.
--    - Numbers are not checked against their base.
--    - Only a line feed ends a line. Tabulators count as one column.
--    - Between tokens there may be blanks, U+0009 to U+000D, U+0085 and U+00A0. The other separators of RM 2.2 are
--      above U+00C0 and so count as letters.
--    - A string ends at the end of its line, with a problem if its quote is missing. A character literal
--      that is a line feed is a problem, and its first apostrophe a token of its own. A character that begins no
--      token is skipped, with a problem. There are no other problems here, and no exceptions for broken text.
--
--  SPARK: proved is that for any text up to Max_Length, invalid UTF-8 included, Read ends without a run-time error and
--  leaves what Is_Read says, and that the other subprograms have no run-time error if their preconditions hold.
--  Callers that are not proved have to keep to these; they are checked at run time (Assertion_Error). Whoever changes
--  the lists of a Source later on is responsible for them.
--  Not covered: that the tokens are the right ones, for which there is test/language.test.mjs, and that memory
--  suffices.
package Tokens with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   --  Text is a string literal, also as an operator symbol. Operator includes all delimiters. None is no kind of a
   --  token, but the answer for places without one. src/ada/syntax.js has the same order.
   type Kinds is (Keyword, Identifier, Number, Text, Char, Operator, None);

   --  What a token is, as far as the parser and the layout ask: a reserved word or a delimiter. Operators are in no
   --  order of precedence.
   type Words is
     (No_Word, K_Abort, K_Abs, K_Abstract, K_Accept, K_Access, K_Aliased, K_All, K_And, K_Array, K_At, K_Begin, K_Body,
      K_Case, K_Constant, K_Declare, K_Delay, K_Delta, K_Digits, K_Do, K_Else, K_Elsif, K_End, K_Entry, K_Exception,
      K_Exit, K_For, K_Function, K_Generic, K_Goto, K_If, K_In, K_Interface, K_Is, K_Limited, K_Loop, K_Mod, K_New,
      K_Not, K_Null, K_Of, K_Or, K_Others, K_Out, K_Overriding, K_Package, K_Parallel, K_Pragma, K_Private, K_Procedure,
      K_Protected, K_Raise, K_Range, K_Record, K_Rem, K_Renames, K_Requeue, K_Return, K_Reverse, K_Select, K_Separate,
      K_Some, K_Subtype, K_Synchronized, K_Tagged, K_Task, K_Terminate, K_Then, K_Type, K_Until, K_Use, K_When, K_While,
      K_With, K_Xor, Arrow, Dots, Power, Assign, Not_Equal, At_Least, At_Most, Open_Label, Close_Label, Box, Minus,
      Plus, Star, Slash, Ampersand, Equal, Less, Greater, Bar, Colon, Semicolon, Comma, Dot, Open_Paren, Close_Paren,
      Open_Bracket, Close_Bracket, Target_Name, Tick);
   subtype Keywords is Words range K_Abort .. K_Xor;
   subtype Operators is Words range Arrow .. Tick;

   type Word_Set is array (Words) of Boolean;

   --  In lower case
   function Image (W : Keywords) return String
   with Post => Image'Result'First = 1 and then Image'Result'Length <= 12;

   --  One line of comment, with its dashes and without white space at its end.
   --  From .. To - 1 are bytes, At_Unit is From in UTF-16 units
   type Comment is record
      From, To        : Natural;
      At_Unit, Length : Natural;  --  in UTF-16 units
      Column          : Natural;  --  in UTF-16 units, from 0 on
      Verbatim        : Boolean;  --  keeps its own line break and spacing
      Blank           : Boolean;  --  after an empty line
      Own             : Boolean;  --  on a line without code
   end record;
   package Comment_Lists is new Growing (Comment);

   --  Of a list: First .. Last - 1
   type Slice is record
      First, Last : Natural := 0;
   end record;
   function Is_Empty (S : Slice) return Boolean is (S.First = S.Last);

   --  Comments are in the order of the text, and every one belongs to one token or to Tail in Source. So Lead and Trail
   --  of a token follow each other, directly behind those of the token before it.
   --  A comment is in Trail if it stands on the line of the token, or on the next line and at least 8 columns further
   --  to the right than the code: that is how Layout hangs comments below their line. The lines that follow it in
   --  this way are in Trail too. All others wait for the next token, in its Lead.
   type Token is record
      Kind             : Kinds;
      Word             : Words;  --  also set for an attribute that is spelled like a keyword
      From, To         : Natural;  --  as in Comment, like the next three
      At_Unit, Length  : Natural;
      Column           : Natural;
      Blank, Gap_Blank : Boolean;  --  after an empty line: with its comments, without them
      Lead, Trail      : Slice;  --  comments before it and behind it

      --  Of an opening parenthesis: the closing one, or the last token. Brackets likewise, each kind for itself. 0 for
      --  all other tokens.
      Match            : Natural;
   end record;
   package Token_Lists is new Growing (Token);

   --  An error in the text, for the page. The lexer and Syntax report them here.
   type Problem is record
      From, To  : Natural;  --  in UTF-16 units
      After     : Boolean := False;  --  something is missing after this place
      By_Parser : Boolean := False;
      Message   : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Problem_Lists is new Growing (Problem);

   type Text_Access is access String;

   --  A text and what was read from it. It owns Text and the lists; Free gives them back. A Source that was only
   --  declared is empty, Text is null.
   type Source is limited record
      Text     : Text_Access;
      Units    : Natural := 0;  --  length of the text in UTF-16
      List     : Token_Lists.List;
      Comments : Comment_Lists.List;
      Tail     : Slice;  --  comments behind the last token
      Problems : Problem_Lists.List;

      --  Too_Deep: a parenthesis nested deeper than Max_Depth, brackets included. Unpaired: the first closing
      --  parenthesis that does not fit, else the latest open one; also -1 if the nesting gets too deep before such a
      --  place is found.
      --  Both are tokens, or -1 if there is none. The lexer does not report them: Syntax does, if it found no other
      --  problem.
      Too_Deep : Integer := -1;
      Unpaired : Integer := -1;
   end record;

   --  Of blocks and of parentheses; protects the stack. The parser and the layout call themselves for what is nested.
   --  Text beyond this depth gets a problem, and text with a problem is not laid out.
   Max_Depth : constant := 200;

   Max_Length : constant := 2**27;  --  of a text, in bytes

   --  What Read needs of the Source it fills; true for one that was only declared or was freed.
   function Is_Valid (S : Source) return Boolean is
     (Token_Lists.Is_Valid (S.List)
        and then Comment_Lists.Is_Valid (S.Comments)
        and then Problem_Lists.Is_Valid (S.Problems));

   --  One with a place in the text: Text can be sliced with it. K may be any number.
   function Is_Token (S : Source; K : Integer) return Boolean is
     (Token_Lists.Has (S.List, K)
        and then S.Text /= null
        and then S.Text'First = 1
        and then S.Text'Last <= Max_Length
        and then S.List.Data (K).From <= S.List.Data (K).To
        and then S.List.Data (K).To <= S.Text'Last);

   --  Tokens A .. B - 1, each behind the one before it
   function Is_Row (S : Source; A, B : Integer) return Boolean is
     (A >= B
        or else (Token_Lists.Is_Valid (S.List)
                   and then A >= 0
                   and then Is_Token (S, B - 1)
                   and then (for all K in A .. B - 1 =>
                               Is_Token (S, K)
                                 and then S.List.Data (K).To <= S.List.Data (B - 1).To
                                 and then (K = A or else S.List.Data (K - 1).To <= S.List.Data (K).From))));

   function Is_Slice (L : Slice; Count : Natural) return Boolean is (L.First <= L.Last and then L.Last <= Count)
   with Ghost;

   --  What the lexer promises for any text: each token satisfies Is_Token, any tokens in a row satisfy Is_Row, and no
   --  index leads out of its list. It is for proofs only and never evaluated at run time.
   function Is_Read (S : Source) return Boolean is
     (Is_Valid (S)
        and then S.Text /= null
        and then S.Text'First = 1
        and then S.Text'Last <= Max_Length
        and then S.List.Count <= S.Text'Length
        and then S.Comments.Count <= S.Text'Length
        and then (for all K in 0 .. S.List.Count - 1 =>
                    S.List.Data (K).From <= S.List.Data (K).To
                      and then S.List.Data (K).To <= S.Text'Last
                      and then S.List.Data (K).At_Unit <= 2 * S.List.Data (K).From
                      and then S.List.Data (K).Length <= 2 * (S.List.Data (K).To - S.List.Data (K).From)
                      and then Is_Slice (S.List.Data (K).Lead, S.Comments.Count)
                      and then Is_Slice (S.List.Data (K).Trail, S.Comments.Count)
                      and then S.List.Data (K).Match < S.List.Count)
        and then (for all K in 0 .. S.List.Count - 1 =>
                    (for all Before in 0 .. K - 1 => S.List.Data (Before).To <= S.List.Data (K).From))
        and then (for all K in 0 .. S.Comments.Count - 1 =>
                    S.Comments.Data (K).From <= S.Comments.Data (K).To
                      and then S.Comments.Data (K).To <= S.Text'Last)
        and then Is_Slice (S.Tail, S.Comments.Count)
        and then S.Too_Deep < S.List.Count
        and then S.Unpaired < S.List.Count)
   with Ghost;

   --  Replaces what S held. Text may be the text of S itself, or a part of it that begins at 1. The memory of the lists
   --  is used again.
   procedure Read (S : in out Source; Text : String)
   with
     Always_Terminates,
     Pre  => Text'First = 1 and then Text'Length <= Max_Length and then Is_Valid (S),
     Post => Is_Read (S) and then S.Problems.Count <= Max_Length;

   --  Gives the text and the lists back. S can be filled again with Read.
   procedure Free (S : in out Source)
   with Always_Terminates, Post => Is_Valid (S) and then S.List.Count = 0;

   --  Adds a problem behind the others. From and To are UTF-16 units; the parameters are those of Problem.
   procedure Report
     (Problems : in out Problem_Lists.List; From, To : Natural; Message : String; After, By_Parser : Boolean := False)
   with
     Always_Terminates,
     Pre  => Problem_Lists.Is_Valid (Problems) and then Problems.Count < Problem_Lists.Max_Count,
     Post => Problem_Lists.Is_Valid (Problems) and then Problems.Count = Problems.Count'Old + 1;

   function Count (S : Source) return Natural is (S.List.Count) with Inline;

   --  Outside the text there are only tokens of kind None and without a word, so that the parser can look ahead and
   --  back without asking for the end. K may be any number, also a negative one.
   function Word_At (S : Source; K : Integer) return Words is
     (if Token_Lists.Has (S.List, K) then S.List.Data (K).Word else No_Word)
     with Inline;
   function Kind_At (S : Source; K : Integer) return Kinds is
     (if Token_Lists.Has (S.List, K) then S.List.Data (K).Kind else None)
     with Inline;
   function Is_Keyword (S : Source; K : Integer; W : Keywords) return Boolean is
     (Token_Lists.Has (S.List, K) and then S.List.Data (K).Word = W and then S.List.Data (K).Kind = Keyword)
     with Inline;

   --  Token K as it is written. The bounds are those within Text; they do not begin at 1.
   function Image (S : Source; K : Natural) return String is
     (S.Text (S.List.Data (K).From + 1 .. S.List.Data (K).To))
     with Pre => Is_Token (S, K), Post => Image'Result'Length = S.List.Data (K).To - S.List.Data (K).From;

   --  Tokens A .. B - 1 without anything between them, for names such as A.B.C. The bounds begin at 1; "" if A >= B.
   function Joined (S : Source; A, B : Integer) return String
   with
     Pre  => Is_Row (S, A, B),
     Post =>
       Joined'Result'First = 1 and then Joined'Result'Length <= (if A >= B then 0 else S.List.Data (B - 1).To);

end Tokens;
