--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Indefinite_Ordered_Maps;
with Long_Texts;
with Storage.Strings; use Storage.Strings;

package body Storage.Declarations is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   --  A word, a literal or a single character other than white space, as Text (First .. Last). Comments are no tokens.
   --  Numbers fall apart at a ".", and "=>" or ":=" are two tokens; for finding declarations that does no harm.
   type Token is record
      First, Last : Positive;
   end record;
   package Token_Vectors is new Ada.Containers.Vectors (Positive, Token);

   subtype Word is Character with
     Static_Predicate => Word in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_' | Character'Val (128) .. Character'Val (255);

   --  Reserved words after which an apostrophe starts a character literal
   Before_Literal : constant String_Sets.Set :=
     To_Set (["and", "case", "else", "elsif", "if", "in", "is", "mod", "not", "or", "range", "rem", "return", "then", "when", "while", "xor"]);

   --  Tick tells an attribute or qualified expression from a character literal: '(' must not open a parenthesis,
   --  and the apostrophe in X'(1) must not hide one. After a name, a closing parenthesis or a string it belongs to
   --  these, after a reserved word such as "when" it begins a literal. A literal may hold a character of several
   --  bytes, hence the search for its end behind all UTF-8 continuation bytes. A string ends with its line at the
   --  latest.
   function Tokens (Text : String) return Token_Vectors.Vector is
      I, From : Integer := Text'First;
      Tick    : Boolean := False;                          --  after a name an apostrophe is not the start of a literal
      R       : Token_Vectors.Vector;
   begin
      while I <= Text'Last loop
         From := I;
         if Text (I) <= ' ' then
            I := I + 1;
         elsif Text (I) = '-' and then I < Text'Last and then Text (I + 1) = '-' then
            while I <= Text'Last and then Text (I) /= LF loop
               I := I + 1;
            end loop;
         else
            if Text (I) in Word then
               while I <= Text'Last and then Text (I) in Word loop
                  I := I + 1;
               end loop;
            elsif Text (I) = '"' then
               I := I + 1;
               while I <= Text'Last and then Text (I) not in '"' | LF loop
                  I := I + 1;
               end loop;
               I := I + 1;
            elsif Text (I) = ''' and then not Tick then
               declare
                  Next : Integer := I + 2;
               begin
                  while Next <= Text'Last and then Text (Next) in Character'Val (128) .. Character'Val (191) loop
                     Next := Next + 1;
                  end loop;
                  I := (if Next <= Text'Last and then Text (Next) = ''' then Next + 1 else I + 1);
               end;
            else
               I := I + 1;
            end if;
            I := Integer'Min (I, Text'Last + 1);
            R.Append (Token'(From, I - 1));
            Tick := Text (I - 1) in Word | ')' | ']' | '"' and then not Before_Literal.Contains (Lower (Text (From .. I - 1)));
         end if;
      end loop;
      return R;
   end Tokens;

   --  One pass over the tokens with a stack of the open constructs: Depth is 0 outside of the unit, 1 directly
   --  inside it. A ";" at depth 0 or 1, outside of parentheses and of a generic formal part, ends a part. What
   --  opens a construct is "is" of a body, package, task or protected unit, and "declare", "record", "case", "if",
   --  "loop", "select", "do" and a "begin" that belongs to none of these; "end" closes the last one. Where the text
   --  contradicts this, Known stays False: then the texts are compared by lines, which is always possible.
   --
   --  Not every "is" opens something, so Head keeps what the next one belongs to: the first of the words "package",
   --  "procedure", "type" and so on since the last ";" or "is". In_Generic is True from "generic" to the word that
   --  begins the generic unit itself; "with procedure" and the like are formal parameters and do not end it.
   procedure Cut (Text : String; Parts : out Part_Vectors.Vector; Known : out Boolean) is
      T     : constant Token_Vectors.Vector := Tokens (Text);
      Count : constant Natural := Natural (T.Length);

      --  Token K in lower case, "" outside of the text, so that looking ahead and back needs no checks
      function S (K : Integer) return String is (if K in 1 .. Count then Lower (Text (T (K).First .. T (K).Last)) else "");

      --  A text that is nested deeper is not Known.
      Max_Depth : constant := 250;

      type Frame is record
         Body_Like : Boolean := False;                      --  has declarations, then perhaps "begin"
         Begun     : Boolean := False;
      end record;
      Open  : array (1 .. Max_Depth) of Frame;
      Depth : Natural := 0;
      Paren : Natural := 0;
      Bad   : Boolean := False;

      --  What an "is" belongs to
      type Heads is (None, Unit, Subprogram, Other);

      Head       : Heads := None;
      Start      : Boolean := True;                         --  at the first word of a declaration or statement
      In_Generic : Boolean := False;
      In_Private : Boolean := False;
      From       : Positive := 1;                           --  first token of the part being read
      At_Char    : Positive := Text'First;                  --  and where its text starts
      Seen       : String_Sets.Set;

      package Counts is new Ada.Containers.Indefinite_Ordered_Maps (String, Positive);
      Times : Counts.Map;

      --  Opens a construct. Bad is checked at the end of each step of the loop below.
      procedure Push (Body_Like : Boolean) is
      begin
         if Depth = Max_Depth then
            Bad := True;
         else
            Depth := Depth + 1;
            Open (Depth) := (Body_Like, False);
         end if;
      end Push;

      --  Tokens First .. Last in lower case with blanks between them, up to the first of these stops that is outside of
      --  parentheses
      function Until_Stop (First, Last : Positive; Stops : String_Sets.Set) return String is
         R     : Unbounded_String;
         Level : Natural := 0;
      begin
         for K in First .. Last loop
            exit when Level = 0 and then Stops.Contains (S (K));
            if S (K) in "(" | "[" then
               Level := Level + 1;
            elsif S (K) in ")" | "]" and then Level > 0 then
               Level := Level - 1;
            end if;
            Append (R, (if Length (R) = 0 then "" else " ") & S (K));
         end loop;
         return To_String (R);
      end Until_Stop;

      --  A set of these words, always with ";"
      function Stops (A : String; B, C, D, E, F : String := ";") return String_Sets.Set is
         R : String_Sets.Set;
      begin
         R.Include (A);
         R.Include (B);
         R.Include (C);
         R.Include (D);
         R.Include (E);
         R.Include (F);
         return R;
      end Stops;

      --  The part ends with token Last: name it and go on after the end of its line.
      --  Key and name follow from its words unless they are given. If more tokens follow on this line nothing happens
      --  yet, and the part goes on to a later end.
      procedure Finish (Last : Natural; Key_Of, Name_Of : String := "") is
         Line_End : Integer := (if Last = 0 then Text'First - 1 else T (Last).Last);
         First    : Integer := From;
         Key      : Unbounded_String := To_Unbounded_String (Key_Of);
         Name     : Unbounded_String := To_Unbounded_String (Name_Of);
      begin
         while Line_End < Text'Last and then (Line_End < Text'First or else Text (Line_End) /= LF) loop
            Line_End := Line_End + 1;
         end loop;
         if Last < Count and then T (Last + 1).First <= Line_End and then Key_Of /= "begin" then
            return;                                         --  more follows on the same line: one part together
         end if;
         if Key_Of = "" then
            while S (First) in "generic" | "overriding" | "not" | "private" | "limited" and then First < Last loop
               First := First + 1;
            end loop;
            if S (From) = "generic" then                    --  the formal part goes with what it is for
               while First < Last and then not (S (First) in "package" | "procedure" | "function" and then S (First - 1) in ";" | "generic")
               loop
                  First := First + 1;
               end loop;
            end if;
            if S (First) in "procedure" | "function" | "entry" then
               Key := To_Unbounded_String (Until_Stop (First, Last, Stops ("is", "with", "renames", "when")));
            elsif S (First) in "package" | "task" | "protected" | "type" | "subtype" then
               Key := To_Unbounded_String (Until_Stop (First, Last, Stops ("is", "with", "renames", "(")));
            elsif S (First) = "for" then
               Key := To_Unbounded_String (Until_Stop (First, Last, Stops ("use")));
            elsif S (First) in "with" | "use" | "pragma" | "end" then
               Key := To_Unbounded_String (Until_Stop (First, Last, Stops (";")));
            else
               Key := To_Unbounded_String (Until_Stop (First, Last, Stops (":")));
            end if;
            declare
               K : Integer := (if First < Last and then S (First) in "procedure" | "function" | "entry" | "package" | "task" | "protected"
                                 | "type" | "subtype" | "for" | "end" then First + 1 else First);
            begin
               if S (K) in "body" | "type" and then K < Last then
                  K := K + 1;
               end if;
               if S (First) in "with" | "use" | "pragma" then
                  Name := To_Unbounded_String (Trimmed (Text (T (First).First .. T (Last).Last)));
               elsif First <= Last then
                  Name := To_Unbounded_String (Text (T (K).First .. T (K).Last));
                  while S (K + 1) = "." and then K + 2 <= Last loop
                     Append (Name, "." & Text (T (K + 2).First .. T (K + 2).Last));
                     K := K + 2;
                  end loop;
               end if;
            end;
         end if;
         if In_Private and then Key_Of = "" then
            Key := "private: " & Key;
         end if;

         --  The same name again, such as an incomplete type and its full declaration, or a procedure and its body
         declare
            N : constant Positive := (if Times.Contains (To_String (Key)) then Times (To_String (Key)) + 1 else 1);
         begin
            Times.Include (To_String (Key), N);
            if N > 1 then
               Append (Key, N'Image);
            end if;
         end;
         Parts.Append (Part'(At_Char, Line_End, Key, Name));
         From := Last + 1;
         At_Char := Line_End + 1;
      end Finish;

   begin
      Parts.Clear;
      Known := False;
      if Count = 0 then
         return;
      end if;
      for K in 1 .. Count loop
         declare
            Now    : constant String := S (K);
            Before : constant String := S (K - 1);
            Was    : constant Boolean := Start;
         begin
            Start := False;
            if Now in "(" | "[" then
               Paren := Paren + 1;
            elsif Now in ")" | "]" then
               if Paren = 0 then
                  return;
               end if;
               Paren := Paren - 1;
            elsif Paren > 0 or else Before = "'" then
               null;                                        --  expressions and attributes open nothing
            elsif Now = ";" then
               Head := None;
               Start := True;
               if Depth <= 1 and then not In_Generic then
                  Finish (K);
               end if;
            elsif Now = "generic" then
               In_Generic := True;
               Start := True;
            elsif Now in "package" | "procedure" | "function" | "entry" | "task" | "protected" then
               if Was and then Before /= "with" then
                  In_Generic := False;
               end if;
               if Head = None then
                  Head := (if Now in "package" | "task" | "protected" then Unit else Subprogram);
               end if;
            elsif Now in "type" | "subtype" then
               if Head = None then
                  Head := Other;
               end if;
            elsif Now in "overriding" | "not" and then Was then
               Start := True;
            elsif Now = "private" and then Was and then Depth = 1 and then S (K + 1) not in "with" | "package" then
               --  The private part. A declaration that has not ended before it is one that this scan did not
               --  understand.
               if K > From then
                  return;
               end if;
               Finish (K, "private", "private");
               In_Private := True;
               Start := True;
            elsif Now = "private" and then Was then
               Start := True;                               --  private with, private package
            elsif Now = "is" then
               --  Instances, abstract, separate and null ones, expression functions and "is <>" have no "end".
               if Head in Unit | Subprogram and then S (K + 1) not in "new" | "abstract" | "separate" | "null" | "(" | "<" | "[" then
                  Push (Body_Like => True);
                  Start := True;
                  if Depth = 1 and then not Bad then
                     Finish (K, "head", "head of the unit");
                  end if;
               end if;
               Head := None;
            elsif Now = "begin" then
               --  Either that of the innermost body or block with declarations, or a block without any
               if Depth > 0 and then Open (Depth).Body_Like and then not Open (Depth).Begun then
                  Open (Depth).Begun := True;
                  if Depth = 1 then
                     if K > From then
                        return;
                     end if;
                     From := K;
                  end if;
               else
                  Push (Body_Like => True);
                  if Depth in 1 .. Max_Depth then
                     Open (Depth).Begun := True;
                  end if;
               end if;
               Start := True;
            elsif Now = "declare" then
               Push (Body_Like => True);
               Start := True;
            elsif Now = "end" then
               if Depth = 0 then
                  return;
               end if;
               Depth := Depth - 1;
            elsif Now in "record" | "case" | "if" | "loop" | "select" and then Before not in "end" | "null" then
               Push (Body_Like => False);
               if Now = "case" and then Head = None then
                  Head := Other;
               end if;
            elsif Now = "do" then
               Push (Body_Like => False);
            end if;
            if Bad then
               return;
            elsif Depth = 1 and then Open (1).Begun then
               --  Statements have no names: they stay together, and are compared by lines.
               declare
                  Level : Natural := 0;
               begin
                  for J in K + 1 .. Count loop
                     if S (J) in "(" | "[" then
                        Level := Level + 1;
                     elsif S (J) in ")" | "]" and then Level > 0 then
                        Level := Level - 1;
                     end if;
                  end loop;
                  if S (Count) /= ";" or else Level > 0 then
                     return;
                  end if;
               end;
               Finish (Count, "begin", "statements");
               exit;
            end if;
         end;
      end loop;

      --  All tokens are in parts, and the unit is closed or its statements took the rest.
      Known := From > Count and then Paren = 0 and then (Depth = 0 or else (Depth = 1 and then Open (1).Begun));
      if Known and then At_Char <= Text'Last then           --  comments at the very end
         Parts.Append (Part'(At_Char, Text'Last, To_Unbounded_String ("tail"), To_Unbounded_String ("end")));
      end if;

      --  A name that looks like a counted one
      for P of Parts loop
         if Seen.Contains (To_String (P.Key)) then
            Known := False;
         end if;
         Seen.Include (To_String (P.Key));
      end loop;
   end Cut;

end Storage.Declarations;
