--  SPDX-License-Identifier: AGPL-3.0-or-later

--  The lexer: Ada text to tokens, each with the comments around it. Texts are UTF-8.
--  Offsets into them, tokens and comments count from 0. The page counts UTF-16 units,
--  so every place has both.

with Ada.Strings.Unbounded;
with Growing;

package Tokens with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   type Kinds is (Keyword, Identifier, Number, Text, Char, Operator, None);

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

   function Image (W : Keywords) return String;  --  in lower case

   --  From .. To - 1 are bytes, At_Unit is From in UTF-16 units
   type Comment is record
      From, To        : Natural;
      At_Unit, Length : Natural;  --  in UTF-16 units
      Column          : Natural;
      Verbatim        : Boolean;  --  keeps its own line break and spacing
      Blank           : Boolean;  --  after an empty line
      Own             : Boolean;  --  on a line without code
   end record;
   package Comment_Lists is new Growing (Comment);

   type Slice is record  --  of a list: First .. Last - 1
      First, Last : Natural := 0;
   end record;
   function Is_Empty (S : Slice) return Boolean is (S.First = S.Last);

   type Token is record
      Kind             : Kinds;
      Word             : Words;  --  also set for an attribute that is spelled like a keyword
      From, To         : Natural;
      At_Unit, Length  : Natural;
      Column           : Natural;
      Blank, Gap_Blank : Boolean;  --  after an empty line: with its comments, without them
      Lead, Trail      : Slice;  --  comments before it and behind it
      Match            : Natural;  --  of an opening parenthesis: the closing one, or the last token
   end record;
   package Token_Lists is new Growing (Token);

   type Problem is record
      From, To  : Natural;  --  in UTF-16 units
      After     : Boolean := False;  --  something is missing after this place
      By_Parser : Boolean := False;
      Message   : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Problem_Lists is new Growing (Problem);

   type Text_Access is access String;

   type Source is limited record
      Text     : Text_Access;
      Units    : Natural := 0;  --  length of the text in UTF-16
      List     : Token_Lists.List;
      Comments : Comment_Lists.List;
      Tail     : Slice;  --  comments behind the last token
      Problems : Problem_Lists.List;
      Too_Deep : Integer := -1;  --  a parenthesis nested deeper than anybody can read
      Unpaired : Integer := -1;  --  the first closing parenthesis that does not fit, else the latest open one
   end record;

   Max_Depth : constant := 200;  --  of blocks and of parentheses; protects the stack

   Max_Length : constant := 2**27;  --  of a text, in bytes

   function Is_Valid (S : Source) return Boolean is
     (Token_Lists.Is_Valid (S.List)
        and then Comment_Lists.Is_Valid (S.Comments)
        and then Problem_Lists.Is_Valid (S.Problems));

   function Is_Token (S : Source; K : Integer) return Boolean is  --  one with a place in the text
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

   --  What the lexer promises for any text: each token satisfies Is_Token, any tokens in a
   --  row satisfy Is_Row, and no index leads out of its list.
   function Is_Read (S : Source) return Boolean is
     (Is_Valid (S)
        and then S.Text /= null
        and then S.Text'First = 1
        and then S.Text'Last <= Max_Length
        and then (for all K in 0 .. S.List.Count - 1 =>
                    S.List.Data (K).From <= S.List.Data (K).To
                      and then S.List.Data (K).To <= S.Text'Last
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

   procedure Read (S : in out Source; Text : String)  --  replaces what S held
   with
     Always_Terminates,
     Pre  => Text'First = 1 and then Text'Length <= Max_Length and then Is_Valid (S),
     Post => Is_Read (S);

   procedure Free (S : in out Source)
   with Always_Terminates, Post => Is_Valid (S) and then S.List.Count = 0;

   procedure Report (S : in out Source; From, To : Natural; Message : String; After, By_Parser : Boolean := False)
   with
     Always_Terminates,
     Pre  => Problem_Lists.Is_Valid (S.Problems) and then S.Problems.Count < Problem_Lists.Max_Count,
     Post => Problem_Lists.Is_Valid (S.Problems) and then S.Problems.Count = S.Problems.Count'Old + 1;

   function Count (S : Source) return Natural is (S.List.Count) with Inline;

   --  Outside the text there are only tokens of kind None
   function Word_At (S : Source; K : Integer) return Words is
     (if Token_Lists.Has (S.List, K) then S.List.Data (K).Word else No_Word)
     with Inline;
   function Kind_At (S : Source; K : Integer) return Kinds is
     (if Token_Lists.Has (S.List, K) then S.List.Data (K).Kind else None)
     with Inline;
   function Is_Keyword (S : Source; K : Integer; W : Keywords) return Boolean is
     (Token_Lists.Has (S.List, K) and then S.List.Data (K).Word = W and then S.List.Data (K).Kind = Keyword)
     with Inline;

   function Image (S : Source; K : Natural) return String is
     (S.Text (S.List.Data (K).From + 1 .. S.List.Data (K).To))
     with Pre => Is_Token (S, K), Post => Image'Result'Length = S.List.Data (K).To - S.List.Data (K).From;

   function Joined (S : Source; A, B : Integer) return String  --  tokens A .. B - 1 without anything between them
   with Pre => Is_Row (S, A, B);

end Tokens;
