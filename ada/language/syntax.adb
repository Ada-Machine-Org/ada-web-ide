--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Tokens;
use Tokens;
with Unicode_Text;

package body Syntax is

   Syntax_Error : exception;  --  never leaves Parse: Read_Items handles it

   No_Words       : constant Word_Set := [others => False];
   At_End         : constant Word_Set := [K_End => True, others => False];
   Begin_Or_End   : constant Word_Set := [K_Begin | K_End => True, others => False];
   Private_Or_End : constant Word_Set := [K_Private | K_End => True, others => False];

   --  Keywords that begin or end something of their own. Where one turns up while a semicolon or another word is looked
   --  for, that is missing; see Scan for the exceptions.
   Barrier        : constant Word_Set :=
     [K_Begin
      | K_Loop
      | K_Elsif
      | K_Declare
      | K_Exit
      | K_Procedure
      | K_Function
      | K_Package
      | K_Pragma
      | K_End
      | K_Case
      | K_While
      | K_Generic
      | K_Type
      | K_Subtype => True,
      others => False];
   Statement_End  : constant Word_Set :=
     [K_End | K_Exception | K_Else | K_Elsif | K_When | K_Or | K_Then => True, others => False];

   function Only (W : Words) return Word_Set is ([for X in Words => X = W]);

   --  Recursive descent, with P as the place. Each function that reads an item is called with P at its first token and
   --  leaves P behind its last one. A is where the item begins, which is ahead of P if there is a label or a word such
   --  as `overriding` in front.
   procedure Parse (T : in out Tree) is
      S     : Source renames T.Source;
      P     : Integer := 0;  --  the token to read next
      Depth : Natural := 0;  --  of the calls of Read_Item and of variant parts, at most Max_Depth

      Failed_At      : Integer := 0;  --  of the latest Syntax_Error
      Failed_Because : Unbounded_String;
      Failed_Missing : Boolean := False;

      --  A list that is being built
      type Chain is record
         First, Last : Natural := 0;
      end record;

      --  Short names: how many tokens there are; word, kind and text of token K; is the next one the keyword W?
      function Size return Integer is (S.List.Count) with Inline;
      function V (K : Integer) return Words is (Word_At (S, K)) with Inline;
      function K_Of (K : Integer) return Kinds is (Kind_At (S, K)) with Inline;
      function Here (W : Keywords) return Boolean is (Is_Keyword (S, P, W)) with Inline;
      function Img (K : Integer) return String is (if K in 0 .. Size - 1 then Image (S, K) else "");

      --  A syntax error at token K, or at the last one if K is behind it. A message that begins with "missing" is
      --  about the place behind that token.
      procedure Fail (Message : String; K : Integer) with No_Return is
      begin
         Failed_At := Integer'Min (K, Size - 1);
         Failed_Because := To_Unbounded_String (Message);
         Failed_Missing := Message'Length >= 7 and then Message (Message'First .. Message'First + 6) = "missing";
         raise Syntax_Error;
      end Fail;
      procedure Fail (Message : String) with No_Return is
      begin
         Fail (Message, P);
      end Fail;

      ----------------------------
      --  Building items, parts --
      ----------------------------

      function New_Item (Kind : Item_Kinds; A : Integer; B : Integer := 0) return Positive is
      begin
         Item_Lists.Append (T.Items, (Kind => Kind, A => A, B => B, others => <>));
         return T.Items.Count - 1;
      end New_Item;

      procedure Add_Part (I : Positive; Value : Part) is
         Id : constant Natural := T.Parts.Count;
      begin
         Part_Lists.Append (T.Parts, Value);
         if T.Items.Data (I).Last_Part = 0 then
            T.Items.Data (I).Parts := Id;
         else
            T.Parts.Data (T.Items.Data (I).Last_Part).Next := Id;
         end if;
         T.Items.Data (I).Last_Part := Id;
      end Add_Part;

      procedure Add_Line (I : Positive; A, B : Integer; Indent : Natural := 0; Is_Arm : Boolean := False) is
      begin
         Add_Part (I, (Line => (A, B), Indent => Indent, Is_Arm => Is_Arm, others => <>));
      end Add_Line;

      procedure Add_List (I : Positive; First : Natural; Indent : Natural; Role : Roles := No_Role) is
      begin
         Add_Part (I, (Is_List => True, First => First, Indent => Indent, Role => Role, others => <>));
      end Add_List;

      --  A part ahead of the others, of which there must be some
      procedure Put_First (I : Positive; Value : Part) is
         Id : constant Natural := T.Parts.Count;
      begin
         Part_Lists.Append (T.Parts, Value);
         T.Parts.Data (Id).Next := T.Items.Data (I).Parts;
         T.Items.Data (I).Parts := Id;
      end Put_First;

      procedure Link (C : in out Chain; I : Positive) is
      begin
         if C.Last = 0 then
            C.First := I;
         else
            T.Items.Data (C.Last).Next := I;
         end if;
         C.Last := I;
      end Link;

      ---------------
      --  Searching --
      ---------------

      --  Index of the first token outside parentheses, from K on, that is one of Plain or a keyword of Kw not after
      --  Not_After. If there is none ahead of the next semicolon outside parentheses, What is missing.
      --
      --  While somebody types, a line often lacks its end, and the next line must not become part of it. So the search
      --  also fails at a keyword of Barrier, with the place behind the token before it. Such keywords are allowed
      --  inside parentheses if they can belong to an expression there, and behind words they can follow within a line,
      --  as in `access procedure` or `use type`.
      function Scan (K : Integer; Plain, Kw : Word_Set; What : String; Not_After : Words := No_Word) return Integer is
         D : Integer := 0;
      begin
         for I in K .. Size - 1 loop
            declare
               X : Token renames S.List.Data (I);
            begin
               if D = 0
                    and then (Plain (X.Word)
                                or else (Kw (X.Word)
                                           and then X.Kind = Keyword
                                           and then (Not_After = No_Word or else V (I - 1) /= Not_After)))
               then
                  return I;
               end if;
               case X.Word is
                  when No_Word =>
                     null;
                  when Open_Paren | Open_Bracket =>
                     D := D + 1;
                  when Close_Paren | Close_Bracket =>
                     D := D - 1;
                     if D < 0 then
                        Fail ("unexpected """ & Img (I) & """", I);
                     end if;
                  when Semicolon =>
                     if D = 0 then
                        Fail ("missing " & What, I);
                     end if;
                  when others =>
                     if X.Kind = Keyword
                          and then I > K
                          and then Barrier (X.Word)
                          and then not (D > 0 and then X.Word in K_Case | K_Declare | K_Begin | K_Elsif)
                          and then V (I - 1) not in K_Access | K_Protected | K_Use | K_All
                     then
                        Fail ((if D > 0 then "missing "")""" else "missing " & What), I - 1);
                     end if;
               end case;
            end;
         end loop;
         Fail ("missing " & What, Size - 1);
      end Scan;

      Semicolons : constant Word_Set := Only (Semicolon);
      Arrows     : constant Word_Set := Only (Arrow);

      function Semi (K : Integer) return Integer is (Scan (K, Semicolons, No_Words, """;"""));

      function Simple (Kind : Item_Kinds; A, Last : Integer) return Positive is
         I : constant Positive := New_Item (Kind, A, Last + 1);
      begin
         P := Last + 1;
         Add_Line (I, A, P);
         return I;
      end Simple;
      function Simple (Kind : Item_Kinds; A : Integer) return Positive is (Simple (Kind, A, Semi (A + 1)));

      function Same_Name (A, B : String) return Boolean is (Unicode_Text.Lower (A) = Unicode_Text.Lower (B));

      --  `end [name] ;` or `end if;`, the last part of item I.
      --  Word is what has to follow `end`, or No_Word. Name is what may follow; if it is given, another name is an
      --  error, and if it is "", any name is accepted. Opener is the token that is closed, for the message.
      procedure Closing (I : Positive; Word : Words; Name : String; Opener : Integer) is
         A        : constant Integer := P;
         End_Name : Token_Range;
      begin
         if not Here (K_End) then
            Fail
              ((if P >= Size
                then "missing ""end"
                     & (if Word /= No_Word then " " & Image (Word) elsif Name /= "" then " " & Name else "")
                     & ";"""
                else "unexpected """ & Img (P) & """"),
               Integer'Min (P, Size - 1));
         end if;
         P := P + 1;
         if Word /= No_Word then
            if not Here (Word) then
               P := A;
               Fail ("""end " & Image (Word) & ";"" expected to close """ & Img (Opener) & """");
            end if;
            P := P + 1;
         end if;
         if P < Size and then V (P) /= Semicolon then
            End_Name.First := P;
            while P < Size and then V (P) /= Semicolon and then not (K_Of (P) = Keyword and then V (P) /= K_Record) loop
               P := P + 1;
            end loop;
            End_Name.Last := P;
            if Name /= "" and then not Same_Name (Joined (S, End_Name.First, P), Name) then
               Fail ("""end " & Name & ";"" expected", End_Name.First);
            end if;
         end if;
         if Word = K_Record and then Here (K_With) then
            P := Semi (P);
         end if;
         if V (P) /= Semicolon then
            Fail ("missing "";""", Integer'Max (P - 1, A));
         end if;
         P := P + 1;
         Add_Part (I, (Line => (A, P), Closes => True, End_Name => End_Name, others => <>));
      end Closing;

      --  Any item, chosen by its first token
      function Read_Item return Positive;

      --  Items up to a keyword of Stops at the beginning of one, or the end of the text; the first of them, or 0.
      --  Whoever calls it looks at which keyword stands there.
      --
      --  This is also where parsing goes on after a syntax error. The item that failed becomes one of kind Error, which
      --  reaches behind the next semicolon after the failure, or up to a keyword of Stops ahead of that. It always has
      --  at least one token, so the loop ends. The innermost list handles the error, so what is around it is still
      --  read. Items made for the part that failed stay in T.Items, but nothing refers to them.
      function Read_Items (Stops : Word_Set) return Natural is
         List : Chain;
      begin
         while P < Size loop
            exit when K_Of (P) = Keyword and then Stops (V (P));
            declare
               At_Token : constant Integer := P;
               Outside  : constant Natural := Depth;
            begin
               Link (List, Read_Item);
            exception
               when Syntax_Error =>
                  Depth := Outside;
                  declare
                     X : Token renames S.List.Data (if Failed_At in 0 .. Size - 1 then Failed_At else Size - 1);
                     I : Positive;
                  begin
                     Report
                       (S,
                        X.At_Unit,
                        X.At_Unit + X.Length,
                        To_String (Failed_Because),
                        After => Failed_Missing,
                        By_Parser => True);

                     --  Resynchronise after the next semicolon that follows the
                     --  failure.
                     P := Integer'Max (Failed_At, At_Token);
                     while P < Size
                             and then V (P) /= Semicolon
                             and then not (P > At_Token and then K_Of (P) = Keyword and then Stops (V (P)))
                     loop
                        P := P + 1;
                     end loop;
                     if V (P) = Semicolon then
                        P := P + 1;
                     end if;
                     if P = At_Token then
                        P := P + 1;
                     end if;
                     I := New_Item (Error, At_Token, P);
                     Add_Line (I, At_Token, P);
                     Link (List, I);
                  end;
            end;
         end loop;
         return List.First;
      end Read_Items;

      --  A keyword on a line of its own, such as begin or else
      procedure Keyword_Line (I : Positive) is
      begin
         Add_Line (I, P, P + 1);
         P := P + 1;
      end Keyword_Line;

      --  `when ... =>`
      procedure Arms (I : Positive; Indent : Natural) is
         A : Integer;
      begin
         if not Here (K_When) and then not Here (K_End) then
            Fail ("""when"" expected");
         end if;
         while Here (K_When) loop
            A := P;
            P := Scan (P + 1, Arrows, No_Words, """=>""") + 1;
            Add_Line (I, A, P, Indent, Is_Arm => True);
            Add_List (I, Read_Items (Statement_End), Indent + 1);
         end loop;
      end Arms;

      --  Statements with an optional exception part
      procedure Handled (I : Positive; Role : Roles) is
      begin
         Add_List (I, Read_Items (Statement_End), 1, Role);
         if Here (K_Exception) then
            Keyword_Line (I);
            Arms (I, 1);
         end if;
      end Handled;

      --  A.B.C -> the token behind it
      function Qualified (From : Integer) return Integer is
         K : Integer := From;
      begin
         if K_Of (K) not in Identifier | Text then
            Fail ("identifier expected", K);
         end if;
         K := K + 1;
         while V (K) = Dot and then K_Of (K + 1) in Identifier | Text loop
            K := K + 2;
         end loop;
         return K;
      end Qualified;

      --  The components of record I up to `end`, or up to `when` in a variant, whose own variant parts are nested.
      procedure Components (I : Positive; Indent : Natural) is
         Run : Natural;
      begin
         loop
            Run := Read_Items ([K_End | K_Case | K_When => True, others => False]);
            if Run /= 0 then
               Add_List (I, Run, Indent);
            end if;
            exit when not Here (K_Case);
            declare
               A : constant Integer := P;
               X : constant Positive := New_Item (Variant, A);
               W : Integer;
            begin
               Depth := Depth + 1;
               if Depth > Max_Depth then
                  Fail ("nested too deeply");
               end if;
               P := Scan (P + 1, Only (K_Is), No_Words, """is""") + 1;
               Add_Line (X, A, P);
               while Here (K_When) loop
                  W := P;
                  P := Scan (P + 1, Arrows, No_Words, """=>""") + 1;
                  Add_Line (X, W, P, 1, Is_Arm => True);
                  Components (X, 2);
               end loop;
               Closing (X, K_Case, "", A);
               T.Items.Data (X).B := P;
               Add_List (I, X, Indent);
               Depth := Depth - 1;
            end;
         end loop;
      end Components;

      Is_Or_Renames : constant Word_Set := [K_Is | K_Renames => True, others => False];

      function Read_Package (A : Integer) return Positive is
         Is_Body : Boolean;
         Name    : Token_Range;
         K       : Integer;
         I       : Positive;
      begin
         P := P + 1;
         Is_Body := Here (K_Body);
         if Is_Body then
            P := P + 1;
         end if;
         Name := (P, Qualified (P));
         K := Scan (Name.Last, Semicolons, Is_Or_Renames, """is""");
         if V (K) = K_Renames or else (V (K) = K_Is and then V (K + 1) in K_New | K_Separate) then
            I :=
              Simple
                ((if V (K) = K_Renames then Renaming elsif V (K + 1) = K_New then Instance else Stub), A, Semi (K + 1));
            T.Items.Data (I).Name := Name;
            T.Items.Data (I).What := A;
            return I;
         end if;
         if V (K) = Semicolon then
            Fail ("missing ""is""", K);
         end if;
         I := New_Item ((if Is_Body then Package_Body else Package_Spec), A);
         T.Items.Data (I).Name := Name;
         Add_Line (I, A, K + 1);
         P := K + 1;
         Add_List (I, Read_Items (if Is_Body then Begin_Or_End else Private_Or_End), 1, Declarations);
         if not Is_Body and then Here (K_Private) then
            Keyword_Line (I);
            Add_List (I, Read_Items (At_End), 1, Private_Part);
         end if;
         if Is_Body and then Here (K_Begin) then
            Keyword_Line (I);
            Handled (I, Statements);
         end if;
         Closing (I, No_Word, Joined (S, Name.First, Name.Last), A);
         T.Items.Data (I).B := P;
         return I;
      end Read_Package;

      --  A body with declarations and statements; Is_At is the word is, Name what may follow its end.
      function Read_Body (A, Is_At : Integer; Kind : Item_Kinds; Name : String) return Positive is
         I        : constant Positive := New_Item (Kind, A);
         Begin_At : Integer;
      begin
         Add_Line (I, A, Is_At + 1);
         P := Is_At + 1;
         Add_List (I, Read_Items (Begin_Or_End), 1, Declarations);
         if not Here (K_Begin) then
            Fail ("missing ""begin"" for """ & Name & """", Integer'Min (P, Size - 1));
         end if;
         Begin_At := P;
         Keyword_Line (I);
         Handled (I, Statements);
         Closing (I, No_Word, Name, A);
         declare
            X : Item renames T.Items.Data (I);
         begin
            X.B := P;
            X.Is_At := Is_At;
            X.Begin_At := Begin_At;
            X.End_At := T.Parts.Data (X.Last_Part).Line.First;
         end;
         return I;
      end Read_Body;

      function Read_Subprogram (A : Integer) return Positive is
         What : constant Integer := P;
         Name : Token_Range;
         K    : Integer;
         I    : Positive;
      begin
         P := P + 1;
         Name := (P, Qualified (P));
         K := Scan (Name.Last, Semicolons, Is_Or_Renames, """;"" or ""is""");
         if V (K) = Semicolon then
            I := Simple (Subprogram, A, K);
         elsif V (K) = K_Renames then
            I := Simple (Subprogram, A, Semi (K + 1));
            T.Items.Data (I).Is_Renaming := True;
         elsif V (K + 1) in Open_Paren | K_New | K_Abstract | K_Separate | Box
                 or else (V (K + 1) = K_Null and then V (K + 2) in Semicolon | K_With)
         then
            I :=
              Simple
                ((case V (K + 1) is when K_New => Instance, when K_Separate => Stub, when others => Subprogram),
                 A,
                 Semi (K + 1));
            T.Items.Data (I).Is_Complete := V (K + 1) in Open_Paren | K_Null;
         else
            I := Read_Body (A, K, Subprogram_Body, Joined (S, Name.First, Name.Last));
         end if;
         T.Items.Data (I).Name := Name;
         T.Items.Data (I).What := What;
         return I;
      end Read_Subprogram;

      --  Task and protected
      function Read_Concurrent (A : Integer) return Positive is
         What             : constant Integer := P;
         Is_Task          : constant Boolean := Here (K_Task);
         Is_Body, Is_Type : Boolean;
         Name             : Token_Range;
         K                : Integer;
         I                : Positive;
      begin
         P := P + 1;
         Is_Body := Here (K_Body);
         Is_Type := Here (K_Type);
         if Is_Body or else Is_Type then
            P := P + 1;
         end if;
         Name := (P, Qualified (P));
         K := Scan (Name.Last, Semicolons, Only (K_Is), """;"" or ""is""");
         if V (K) = Semicolon then
            I := Simple ((if Is_Task then Task_Unit else Protected_Unit), A, K);
         elsif V (K + 1) = K_Separate then
            I := Simple (Stub, A, Semi (K + 1));
         elsif Is_Body and then Is_Task then
            I := Read_Body (A, K, Task_Body, Joined (S, Name.First, Name.Last));
         else
            I := New_Item ((if Is_Body then Protected_Body elsif Is_Task then Task_Unit else Protected_Unit), A);
            Add_Line (I, A, K + 1);
            P := K + 1;
            Add_List (I, Read_Items (Private_Or_End), 1, Declarations);
            if Here (K_Private) then
               Keyword_Line (I);
               Add_List (I, Read_Items (At_End), 1, Private_Part);
            end if;
            Closing (I, No_Word, Joined (S, Name.First, Name.Last), A);
            T.Items.Data (I).B := P;
         end if;
         T.Items.Data (I).Name := Name;
         T.Items.Data (I).What := What;
         T.Items.Data (I).Is_Type := Is_Type;
         T.Items.Data (I).Is_Concurrent := True;
         return I;
      end Read_Concurrent;

      --  Statements that contain others. A is where the line starts: at the label, if
      --  there is one.
      function Read_Compound (A : Integer; Label : Integer := -1) return Positive is
         Opener : constant Integer := P;
         W      : constant Words := V (P);
         Name   : constant String := (if Label < 0 then "" else Img (Label));
         I      : Positive;

         --  The line from From to Word, which ends the condition or the like. A `then` after `and` does not.
         function Head (From : Integer; Word : Words) return Token_Range is
         begin
            P :=
              Scan
                (P,
                 No_Words,
                 Only (Word),
                 """" & Image (Word) & """",
                 Not_After => (if Word = K_Then then K_And else No_Word))
                + 1;
            Add_Line (I, From, P);
            return (From, P);
         end Head;

         H : Token_Range;
         K : Integer;
      begin
         I :=
           New_Item
             ((case W is
                 when K_If => If_Stmt,
                 when K_Case => Case_Stmt,
                 when K_Loop => Loop_Stmt,
                 when K_While => While_Stmt,
                 when K_For => For_Stmt,
                 when K_Declare | K_Begin => Block_Stmt,
                 when K_Accept => Accept_Stmt,
                 when others => Select_Stmt),
              A);
         case W is
            when K_If =>
               P := P + 1;
               H := Head (A, K_Then);
               Add_List (I, Read_Items (Statement_End), 1);
               while Here (K_Elsif) loop
                  K := P;
                  P := P + 1;
                  H := Head (K, K_Then);
                  Add_List (I, Read_Items (Statement_End), 1);
               end loop;
               if Here (K_Else) then
                  Keyword_Line (I);
                  Add_List (I, Read_Items (Statement_End), 1);
               end if;
               Closing (I, K_If, "", Opener);
            when K_Case =>
               P := P + 1;
               H := Head (A, K_Is);
               Arms (I, 1);
               Closing (I, K_Case, "", Opener);
            when K_Loop | K_While | K_For =>
               H := Head (A, K_Loop);
               Add_List (I, Read_Items (Statement_End), 1);
               Closing (I, K_Loop, Name, Opener);
               T.Items.Data (I).Head := H;
            when K_Declare | K_Begin =>
               if W = K_Declare then
                  P := P + 1;
                  Add_Line (I, A, P);
                  Add_List (I, Read_Items (Begin_Or_End), 1, Declarations);
                  if not Here (K_Begin) then
                     Fail ("missing ""begin""");
                  end if;
               end if;
               Add_Line (I, (if W = K_Declare then P else A), P + 1);
               P := P + 1;
               Handled (I, Statements);
               Closing (I, No_Word, Name, Opener);
            when K_Accept =>
               K := Scan (P + 1, Semicolons, Only (K_Do), """;""");
               if V (K) = Semicolon then
                  return Simple (Accept_Stmt, A, K);
               end if;
               Add_Line (I, A, K + 1);
               P := K + 1;
               Handled (I, No_Role);
               Closing (I, No_Word, Img (Opener + 1), Opener);
            when others =>  --  select
               P := P + 1;
               Add_Line (I, A, P);
               loop
                  if Here (K_When) then
                     K := P;
                     P := Scan (P + 1, Arrows, No_Words, """=>""") + 1;
                     Add_Line (I, K, P, 1);
                  end if;
                  Add_List (I, Read_Items (Statement_End), 1);
                  if Here (K_Or) or else Here (K_Else) then
                     Keyword_Line (I);
                  elsif Here (K_Then) then
                     Add_Line (I, P, P + 2);
                     P := P + 2;
                  else
                     exit;
                  end if;
               end loop;
               Closing (I, K_Select, "", Opener);
         end case;
         T.Items.Data (I).B := P;
         return I;
      end Read_Compound;

      --  The item is that of the unit. The word generic and the formals become its first two parts.
      function Read_Generic (A : Integer) return Positive is
         List : Chain;
         I    : Positive;

         --  Formals may contain procedure, package, function and type
         function Formal_End return Integer is
            D : Integer := 0;
         begin
            for K in P .. Size - 1 loop
               case V (K) is
                  when Open_Paren =>
                     D := D + 1;
                  when Close_Paren =>
                     D := D - 1;
                  when Semicolon =>
                     if D = 0 then
                        return K;
                     end if;
                  when others =>
                     null;
               end case;
            end loop;
            Fail ("missing "";""", Size - 1);
         end Formal_End;
      begin
         P := P + 1;
         while P < Size and then V (P) not in K_Package | K_Procedure | K_Function loop
            if Here (K_With) or else Here (K_Type) then
               Link (List, Simple (Formal, P, Formal_End));
            elsif Here (K_Pragma) or else Here (K_Use) or else K_Of (P) = Identifier then
               Link (List, Simple (Plain, P, Formal_End));
            else
               Fail ("generic formal expected");
            end if;
         end loop;
         if P >= Size then
            Fail ("missing ""package"", ""procedure"" or ""function""", Size - 1);
         end if;
         I := Read_Item;
         T.Items.Data (I).Is_Generic := True;
         T.Items.Data (I).Generic_At := A;
         T.Items.Data (I).Start := A;
         Put_First (I, (Is_List => True, First => List.First, Role => Formals, Indent => 1, others => <>));
         Put_First (I, (Line => (A, A + 1), others => <>));
         return I;
      end Read_Generic;

      --  Without the check of the depth
      function Read_One return Positive is
         A : constant Integer := P;
         K : Integer;
         I : Positive;
      begin
         if K_Of (P) /= Keyword then
            if V (P) = Open_Label then
               return Simple (Label, A, Scan (P + 1, Only (Close_Label), No_Words, """>>"""));
            elsif K_Of (P) not in Identifier | Text and then V (P) /= Target_Name then
               Fail ("unexpected """ & Img (P) & """");
            elsif K_Of (P) = Identifier
                    and then V (P + 1) = Colon
                    and then K_Of (P + 2) = Keyword
                    and then V (P + 2) in K_Loop | K_While | K_For | K_Declare | K_Begin
            then
               P := P + 2;
               I := Read_Compound (A, A);
               T.Items.Data (I).Label := A;
               return I;
            end if;

            --  Object, number, exception and component declarations, or a statement.
            return Simple (Plain, A, Semi (P));
         end if;
         case V (P) is
            when K_If | K_Case | K_Loop | K_While | K_Declare | K_Begin | K_Accept | K_Select =>
               return Read_Compound (A);
            when K_For =>
               K := P + 1;
               while K < Size and then V (K) not in K_In | K_Of | K_Use | K_Loop | Semicolon loop
                  K := K + 1;
               end loop;
               if V (K) /= K_Use then
                  return Read_Compound (A);
               elsif V (K + 1) /= K_Record then
                  return Simple (Rep, A);
               end if;
               I := New_Item (Rep, A);
               P := K + 2;
               if Here (K_At) then
                  P := Semi (P) + 1;
               end if;
               Add_Line (I, A, P);
               Add_List (I, Read_Items (At_End), 1);
               Closing (I, K_Record, "", A);
               T.Items.Data (I).B := P;
               return I;
            when K_Generic =>
               return Read_Generic (A);
            when K_Package =>
               return Read_Package (A);
            when K_Overriding | K_Not =>
               P := P + (if V (P) = K_Not then 2 else 1);
               return Read_Subprogram (A);
            when K_Procedure | K_Function =>
               return Read_Subprogram (A);
            when K_Task | K_Protected =>
               return Read_Concurrent (A);
            when K_Entry =>
               K := Scan (P + 1, Semicolons, Only (K_Is), """;""");
               return
                 (if V (K) = Semicolon then Simple (Entry_Spec, A, K) else Read_Body (A, K, Entry_Body, Img (A + 1)));
            when K_Separate =>
               K := Scan (P + 1, No_Words, [Keywords => True, others => False], "unit");
               P := K;
               I := Read_Item;
               T.Items.Data (I).Start := A;
               Put_First (I, (Line => (A, K), others => <>));
               return I;
            when K_Type =>
               K := Scan (P + 1, Semicolons, Only (K_Record), """;""", Not_After => K_Null);
               if V (K) = Semicolon then
                  return Simple (Type_Decl, A, K);
               end if;
               I := New_Item (Type_Decl, A);
               Add_Line (I, A, K + 1);
               P := K + 1;
               Components (I, 1);
               Closing (I, K_Record, "", A);
               T.Items.Data (I).B := P;
               return I;
            when K_Return =>
               K := Scan (P + 1, Semicolons, Only (K_Do), """;""");
               if V (K) = Semicolon then
                  return Simple (Return_Stmt, A, K);
               end if;
               I := New_Item (Return_Stmt, A);
               Add_Line (I, A, K + 1);
               P := K + 1;
               Handled (I, No_Role);
               Closing (I, K_Return, "", A);
               T.Items.Data (I).B := P;
               return I;
            when K_Private =>
               if V (P + 1) not in K_Package | K_Procedure | K_Function | K_Generic then
                  return Simple (With_Clause, A);
               end if;
               P := P + 1;  --  a private child unit
               I := Read_Item;
               declare
                  X : Item renames T.Items.Data (I);
               begin
                  X.A := A;
                  if X.Start >= 0 then
                     X.Start := A;
                  end if;
                  if not T.Parts.Data (X.Parts).Is_List then
                     T.Parts.Data (X.Parts).Line.First := A;
                  end if;
               end;
               return I;
            when K_Use =>
               return Simple (Use_Clause, A);
            when K_With | K_Limited =>
               return Simple (With_Clause, A);
            when K_Subtype =>
               return Simple (Subtype_Decl, A);
            when K_Pragma =>
               return Simple (Pragma_Item, A);
            when K_Null =>
               return Simple (Null_Stmt, A, Semi (P));
            when K_Exit =>
               return Simple (Exit_Stmt, A, Semi (P));
            when K_Goto =>
               return Simple (Goto_Stmt, A, Semi (P));
            when K_Raise =>
               return Simple (Raise_Stmt, A, Semi (P));
            when K_Delay =>
               return Simple (Delay_Stmt, A, Semi (P));
            when K_Requeue =>
               return Simple (Requeue_Stmt, A, Semi (P));
            when K_Abort =>
               return Simple (Abort_Stmt, A, Semi (P));
            when K_Terminate =>
               return Simple (Terminate_Stmt, A, Semi (P));
            when K_End =>
               Fail ("unexpected ""end""");
            when others =>
               Fail ("unexpected """ & Img (P) & """");
         end case;
      end Read_One;

      function Read_Item return Positive is
         I : Positive;
      begin
         Depth := Depth + 1;
         if Depth > Max_Depth then
            Fail ("nested too deeply");
         end if;
         I := Read_One;
         Depth := Depth - 1;
         return I;
      end Read_Item;

      --  Two operands in a row: what is missing between them is a semicolon, or an operator.
      --  Expressions are flat ranges of tokens, so Read_Items does not notice this.
      procedure Find_Neighbours is
         D : Integer := 0;
      begin
         for K in 1 .. Size - 1 loop
            declare
               X : Token renames S.List.Data (K - 1);
               Y : Token renames S.List.Data (K);
            begin
               case X.Word is
                  when Open_Paren =>
                     D := D + 1;
                  when Close_Paren =>
                     D := D - 1;
                  when Semicolon =>
                     D := 0;
                  when others =>
                     null;
               end case;
               if (X.Kind in Identifier | Number | Text | Char
                     or else X.Word = Close_Paren
                     or else (X.Word = K_Null and then X.Kind = Keyword and then V (K - 2) /= K_Not))
                    and then (Y.Kind in Identifier | Number | Text | Char
                                or else (Y.Kind = Keyword
                                           and then Y.Word in K_Null | K_Raise | K_Delay | K_Goto | K_Pragma))
               then
                  Report
                    (S,
                     X.At_Unit,
                     X.At_Unit + X.Length,
                     (if D > 0 then "missing operator or "",""" else "missing "";"""),
                     After => True,
                     By_Parser => True);
               end if;
            end;
         end loop;
      end Find_Neighbours;

      --  By place; the order of those at one place stays
      procedure Sort_Problems is
         L    : Problem_Lists.List renames S.Problems;
         Left : Problem_Lists.List;  --  not on the stack, since there can be a hundred thousand

         --  A .. B - 1
         procedure Sort (A, B : Integer) is
            M : constant Integer := (A + B) / 2;
         begin
            if B - A < 2 then
               return;
            end if;
            Sort (A, M);
            Sort (M, B);
            if L.Data (M - 1).From > L.Data (M).From then
               declare
                  I : Integer := A;
                  J : Integer := M;
               begin
                  Problem_Lists.Clear (Left);
                  for K in A .. M - 1 loop
                     Problem_Lists.Append (Left, L.Data (K));
                  end loop;
                  for K in A .. B - 1 loop
                     if J >= B or else (I < M and then Left.Data (I - A).From <= L.Data (J).From) then
                        exit when I >= M;
                        L.Data (K) := Left.Data (I - A);
                        I := I + 1;
                     else
                        L.Data (K) := L.Data (J);
                        J := J + 1;
                     end if;
                  end loop;
               end;
            end if;
         end Sort;
      begin
         Sort (0, L.Count);
         Problem_Lists.Free (Left);
      end Sort_Problems;

   begin
      Item_Lists.Clear (T.Items);
      Part_Lists.Clear (T.Parts);
      Item_Lists.Append (T.Items, (others => <>));
      Part_Lists.Append (T.Parts, (others => <>));
      T.First := (if Size > 0 then Read_Items (No_Words) else 0);

      --  Each of the following checks is only made if no problem is known so far, not even one of the lexer.
      if S.Too_Deep >= 0 and then S.Problems.Count = 0 then
         declare
            X : Token renames S.List.Data (S.Too_Deep);
         begin
            Report (S, X.At_Unit, X.At_Unit + X.Length, "nested too deeply", By_Parser => True);
         end;
      end if;
      if S.Problems.Count = 0 then
         Find_Neighbours;
      end if;
      if S.Unpaired >= 0 and then S.Problems.Count = 0 then
         declare
            X : Token renames S.List.Data (S.Unpaired);
         begin
            Report
              (S,
               X.At_Unit,
               X.At_Unit + X.Length,
               (case X.Word is
                  when Open_Paren => "missing "")""",
                  when Open_Bracket => "missing ""]""",
                  when others => "unexpected """ & Img (S.Unpaired) & """"),
               By_Parser => True);
         end;
      end if;
      Sort_Problems;
   end Parse;

   procedure Free (T : in out Tree) is
   begin
      Tokens.Free (T.Source);
      Item_Lists.Free (T.Items);
      Part_Lists.Free (T.Parts);
   end Free;

end Syntax;
