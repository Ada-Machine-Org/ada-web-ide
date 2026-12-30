--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Syntax;
use Syntax;
with Tokens;
use Tokens;
with Units;
use Units;
with Worlds;
use Worlds;

--  Pieces of a text: where a declaration begins and ends with its comments, the arguments of a call, a declaration on
--  one line, the name of a place. Projects, Plans and Refactorings build on it; the page gets some of it through
--  Project_Calls.
--
--  Places and lengths are bytes from 0 on, as From and To of Tokens.Token, unless a name ends in _Unit: then they are
--  UTF-16 units, as the page counts. Tokens that are asked for must exist, except where it says otherwise.
package Fragments is

   function Tok (U : Unit_Access; K : Natural) return Token is (U.Tree.Source.List.Data (K)) with Inline;
   function Comment_At (U : Unit_Access; C : Natural) return Comment is (U.Tree.Source.Comments.Data (C)) with Inline;

   function Text (U : Unit_Access; From, To : Natural) return String is
     (if From >= To then "" else U.Tree.Source.Text (From + 1 .. To));

   --  Tokens A .. B - 1 and what stands between them
   function Text_Of (U : Unit_Access; A, B : Natural) return String is (Text (U, Tok (U, A).From, Tok (U, B - 1).To));

   --  First and last unit of a token
   function From_Unit (U : Unit_Access; K : Natural) return Natural is (Tok (U, K).At_Unit);
   function To_Unit (U : Unit_Access; K : Natural) return Natural is (Tok (U, K).At_Unit + Tok (U, K).Length);

   --  Where token K begins with the comments before it, and ends with those behind it
   function Lead_From (U : Unit_Access; K : Natural) return Natural is
     (if Is_Empty (Tok (U, K).Lead) then Tok (U, K).From else Comment_At (U, Tok (U, K).Lead.First).From);
   function Trail_To (U : Unit_Access; K : Natural) return Natural is
     (if Is_Empty (Tok (U, K).Trail) then Tok (U, K).To else Comment_At (U, Tok (U, K).Trail.Last - 1).To);

   --  The first token of an item, `generic` and `separate` included
   function First_Token (I : Item) return Natural is (if I.Start >= 0 then I.Start else I.A);

   --  An item with the comments that belong to it. Those ahead of it do up to the last empty line between them.
   function Start_Of (U : Unit_Access; I : Item) return Natural;
   function End_Of (U : Unit_Access; I : Item) return Natural is (Trail_To (U, I.B - 1));

   --  Is there a comment between tokens A and B?
   function Has_Comment (U : Unit_Access; A, B : Natural) return Boolean is
     (for some K in A .. B - 1 => not Is_Empty (Tok (U, K).Trail) or else not Is_Empty (Tok (U, K + 1).Lead));

   --  The place behind the line feed at Place, or Place itself if there is none. A carriage return may stand ahead of
   --  the line feed.
   function Behind_Line (U : Unit_Access; Place : Natural) return Natural;

   --  Where the line of token K begins, if there is nothing but white space ahead of K on it, else where K begins;
   --  Is_Alone says which.
   procedure Line_Of (U : Unit_Access; K : Natural; Place : out Natural; Is_Alone : out Boolean);

   --  The token at a position: a name that contains or touches it, else a literal, else any token; -1 if there is none
   function Token_At (S : Source; Position_Unit : Natural) return Integer;

   --  The first token that begins there, or -1
   function Token_From (U : Unit_Access; Position_Unit : Natural) return Integer;

   --  What stands ahead of a statement, besides the beginning of the text
   subtype Before_Statement is Words
   with Static_Predicate => Before_Statement in Semicolon | K_Then | K_Else | K_Loop | K_Begin | Arrow | K_Is | K_Do;

   --  The first part of the dotted name in which K is
   function Name_Start (U : Unit_Access; K : Natural) return Natural;

   --  The parenthesis that is open at token K, or -1. K may be -1.
   function Open_Around (U : Unit_Access; K : Integer) return Integer;

   --  An argument: tokens A .. B - 1, those of its name and the arrow included. Is_Named: Name => ...
   type Argument is record
      A, B     : Natural;
      Is_Named : Boolean;
   end record;
   package Argument_Lists is new Growing (Argument);

   --  Replaces what List held by the arguments between the parenthesis at Open and its counterpart.
   procedure Read_Arguments (U : Unit_Access; Open : Natural; List : in out Argument_Lists.List);

   --  The words in and out of a parameter: "in", "out" or "in out"
   function Mode_Of (R : Ref) return String;

   --  The name of a type without the words, constraints and default around it, as it is written: of `not null access
   --  A.B (1 .. 3)` A.B
   function Mark_Text (U : Unit_Access; R : Token_Range) return String;

   function Image (R : Ref) return String is (Units.Image (R.U, Sym (R).Tok));

   --  A declaration on one line, without comments, for lists and titles
   function Signature (R : Ref) return String;

   --  The comments of a declaration, joined to prose
   function Prose_Of (R : Ref) return String;

   --  Where a position is, in symbols: "Climate.Measure". Lines change with the width of the view, names do not.
   --  "" if the text holds no unit
   function Where_Is (U : Unit_Access; Position_Unit : Natural) return String;

   --  Is S an identifier (RM 2.3), and no reserved word? Letters of every script are allowed. Whether a rare character
   --  is one is not known exactly here; the compiler has the last word.
   function Is_Identifier (S : String) return Boolean;
   --  Does S (First .. Last) stand alone, without a letter, digit or underscore next to it?
   function Is_Word (S : String; First, Last : Positive) return Boolean;

   function Is_ASCII (S : String) return Boolean is (for all C of S => C < Character'Val (128));
   function Is_Keyword (S : String) return Boolean;

   --  The symbol in whose body token K is: the innermost subprogram, entry or task. Nothing if there is none, or if K
   --  is not in its statements or declarations of its own.
   function Enclosing (U : Unit_Access; K : Natural) return Ref;

end Fragments;
