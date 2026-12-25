--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The lexer: Ada text to tokens, each with the comments around it.
--  Texts are UTF-8. Offsets into them, tokens and comments count from 0. The page counts UTF-16 units, so every place has both.

with Ada.Strings.Unbounded;
with Growing;

package Tokens is

   type Kinds is (Keyword, Identifier, Number, Text, Char, Operator, None);

   type Words is
     (No_Word,
      K_Abort, K_Abs, K_Abstract, K_Accept, K_Access, K_Aliased, K_All, K_And, K_Array, K_At, K_Begin, K_Body, K_Case,
      K_Constant, K_Declare, K_Delay, K_Delta, K_Digits, K_Do, K_Else, K_Elsif, K_End, K_Entry, K_Exception, K_Exit,
      K_For, K_Function, K_Generic, K_Goto, K_If, K_In, K_Interface, K_Is, K_Limited, K_Loop, K_Mod, K_New, K_Not,
      K_Null, K_Of, K_Or, K_Others, K_Out, K_Overriding, K_Package, K_Parallel, K_Pragma, K_Private, K_Procedure,
      K_Protected, K_Raise, K_Range, K_Record, K_Rem, K_Renames, K_Requeue, K_Return, K_Reverse, K_Select, K_Separate,
      K_Some, K_Subtype, K_Synchronized, K_Tagged, K_Task, K_Terminate, K_Then, K_Type, K_Until, K_Use, K_When, K_While,
      K_With, K_Xor,
      Arrow, Dots, Power, Assign, Not_Equal, At_Least, At_Most, Open_Label, Close_Label, Box,
      Minus, Plus, Star, Slash, Ampersand, Equal, Less, Greater, Bar, Colon, Semicolon, Comma, Dot, Open_Paren, Close_Paren,
      Open_Bracket, Close_Bracket, Target_Name, Tick);
   subtype Keywords is Words range K_Abort .. K_Xor;
   subtype Operators is Words range Arrow .. Tick;

   type Word_Set is array (Words) of Boolean;

   function Image (W : Keywords) return String;                 --  in lower case

   --  From .. To - 1 are bytes, At_Unit is From in UTF-16 units
   type Comment is record
      From, To        : Natural;
      At_Unit, Length : Natural;                                --  in UTF-16 units
      Column          : Natural;
      Verbatim        : Boolean;                                --  keeps its own line break and spacing
      Blank           : Boolean;                                --  after an empty line
      Own             : Boolean;                                --  on a line without code
   end record;
   package Comment_Lists is new Growing (Comment);

   type Slice is record                                         --  of a list: First .. Last - 1
      First, Last : Natural := 0;
   end record;
   function Is_Empty (S : Slice) return Boolean is (S.First = S.Last);

   type Token is record
      Kind             : Kinds;
      Word             : Words;                                 --  also set for an attribute that is spelled like a keyword
      From, To         : Natural;
      At_Unit, Length  : Natural;
      Column           : Natural;
      Blank, Gap_Blank : Boolean;                               --  after an empty line: with its comments, without them
      Lead, Trail      : Slice;                                 --  comments before it and behind it
      Match            : Natural;                               --  of an opening parenthesis: the closing one, or the last token
   end record;
   package Token_Lists is new Growing (Token);

   type Problem is record
      From, To  : Natural;                                      --  in UTF-16 units
      After     : Boolean := False;                             --  something is missing after this place
      By_Parser : Boolean := False;
      Message   : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Problem_Lists is new Growing (Problem);

   type Text_Access is access String;

   type Source is limited record
      Text     : Text_Access;
      Units    : Natural := 0;                                  --  length of the text in UTF-16
      List     : Token_Lists.List;
      Comments : Comment_Lists.List;
      Tail     : Slice;                                         --  comments behind the last token
      Problems : Problem_Lists.List;
      Too_Deep : Integer := -1;                                 --  a parenthesis nested deeper than anybody can read
      Unpaired : Integer := -1;                                 --  the first closing parenthesis that does not fit, else the latest open one
   end record;

   Max_Depth : constant := 200;                                 --  of blocks and of parentheses; protects the stack

   procedure Read (S : in out Source; Text : String);           --  replaces what S held
   procedure Free (S : in out Source);
   procedure Report (S : in out Source; From, To : Natural; Message : String; After, By_Parser : Boolean := False);

   function Count (S : Source) return Natural is (S.List.Count) with Inline;

   --  Outside the text there are only tokens of kind None
   function Word_At (S : Source; K : Integer) return Words is
     (if K in 0 .. S.List.Count - 1 then S.List.Data (K).Word else No_Word) with Inline;
   function Kind_At (S : Source; K : Integer) return Kinds is
     (if K in 0 .. S.List.Count - 1 then S.List.Data (K).Kind else None) with Inline;
   function Is_Keyword (S : Source; K : Integer; W : Keywords) return Boolean is
     (K in 0 .. S.List.Count - 1 and then S.List.Data (K).Word = W and then S.List.Data (K).Kind = Keyword) with Inline;

   function Image (S : Source; K : Natural) return String is
     (S.Text (S.List.Data (K).From + 1 .. S.List.Data (K).To));
   function Joined (S : Source; A, B : Integer) return String;  --  tokens A .. B - 1 without anything between them

   function Word_Of (Lower : String) return Words;              --  the keyword of this spelling, or No_Word

end Tokens;
