--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Long_Texts;
with Model;
use Model;
with Unicode_Text;

package body Fragments is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   None : constant := Model.None;

   function Start_Of (U : Unit_Access; I : Item) return Natural is
      L : constant Tokens.Slice := Tok (U, First_Token (I)).Lead;
      C : Natural := L.Last;
   begin
      if Is_Empty (L) then
         return Tok (U, First_Token (I)).From;
      end if;
      loop
         C := C - 1;
         exit when C = L.First or else Comment_At (U, C).Blank;
      end loop;
      return Comment_At (U, C).From;
   end Start_Of;

   --  The character behind Place, or NUL at the end
   function Character_At (U : Unit_Access; Place : Natural) return Character is
     (if Place < U.Tree.Source.Text'Last then U.Tree.Source.Text (Place + 1) else ASCII.NUL);

   function Behind_Line (U : Unit_Access; Place : Natural) return Natural is
     (if Character_At (U, Place) = ASCII.LF
      then Place + 1
      elsif Character_At (U, Place) = ASCII.CR and then Character_At (U, Place + 1) = ASCII.LF
      then Place + 2
      else Place);

   procedure Line_Of (U : Unit_Access; K : Natural; Place : out Natural; Is_Alone : out Boolean) is
   begin
      Place := Tok (U, K).From;
      while Place > 0 and then Character_At (U, Place - 1) in ' ' | ASCII.HT | ASCII.CR loop
         Place := Place - 1;
      end loop;
      Is_Alone := Place = 0 or else Character_At (U, Place - 1) = ASCII.LF;
      if not Is_Alone then
         Place := Tok (U, K).From;
      end if;
   end Line_Of;

   function Token_At (S : Source; Position_Unit : Natural) return Integer is
      type Ranks is (Nothing, Other, Literal, Name);
      Best   : Ranks := Nothing;
      Result : Integer := -1;
      This   : Ranks;
   begin
      for K in 0 .. S.List.Count - 1 loop
         exit when S.List.Data (K).At_Unit > Position_Unit;
         if Position_Unit <= S.List.Data (K).At_Unit + S.List.Data (K).Length then
            This :=
              (case S.List.Data (K).Kind is
                 when Identifier           => Name,
                 when Number | Text | Char => Literal,
                 when others               => Other);
            if This > Best then
               Best := This;
               Result := K;
            end if;
         end if;
      end loop;
      return Result;
   end Token_At;

   function Token_From (U : Unit_Access; Position_Unit : Natural) return Integer is
   begin
      for K in 0 .. Size (U) - 1 loop
         if From_Unit (U, K) = Position_Unit then
            return K;
         end if;
      end loop;
      return -1;
   end Token_From;

   function Name_Start (U : Unit_Access; K : Natural) return Natural is
      A : Natural := K;
   begin
      while A >= 2 and then V (U, A - 1) = Dot loop
         A := A - 2;
      end loop;
      return A;
   end Name_Start;

   function Open_Around (U : Unit_Access; K : Integer) return Integer is
      Depth : Natural := 0;
   begin
      for I in reverse 0 .. K loop
         if V (U, I) = Close_Paren then
            Depth := Depth + 1;
         elsif V (U, I) = Open_Paren then
            if Depth = 0 then
               return I;
            end if;
            Depth := Depth - 1;
         end if;
      end loop;
      return -1;
   end Open_Around;

   procedure Read_Arguments (U : Unit_Access; Open : Natural; List : in out Argument_Lists.List) is
      Last  : constant Natural := Close (U, Open);
      Start : Natural := Open + 1;
      Depth : Natural := 0;
   begin
      Argument_Lists.Clear (List);
      for K in Open + 1 .. Last loop
         if V (U, K) = Open_Paren then
            Depth := Depth + 1;
         elsif V (U, K) = Close_Paren and then K < Last then
            Depth := Integer'Max (0, Depth - 1);
         elsif K = Last or else (V (U, K) = Comma and then Depth = 0) then
            if K > Start then
               Argument_Lists.Append
                 (List, (Start, K, Kind (U, Start) = Identifier and then V (U, Start + 1) = Arrow));
            end if;
            Start := K + 1;
         end if;
      end loop;
   end Read_Arguments;

   function Mode_Of (R : Ref) return String is
      M              : constant Token_Range := Sym (R).Mode;
      Is_In, Is_Out : Boolean := False;
   begin
      for K in M.First .. M.Last - 1 loop
         Is_In := Is_In or else V (R.U, K) = K_In;
         Is_Out := Is_Out or else V (R.U, K) = K_Out;
      end loop;
      return (if not Is_Out then "in" elsif Is_In then "in out" else "out");
   end Mode_Of;

   function Mark_Text (U : Unit_Access; R : Token_Range) return String is
      K : Natural := R.First;
      E : Natural;
   begin
      while K < Size (U) - 1 and then Kind (U, K) = Keyword loop
         K := K + 1;
      end loop;
      E := K + 1;
      while V (U, E) = Dot loop
         E := E + 2;
      end loop;
      if V (U, E) = Tick then
         E := E + 2;
      end if;
      return Text_Of (U, K, Integer'Min (E, Size (U)));
   end Mark_Text;

   ------------------
   --  Declarations --
   ------------------

   --  Tokens A .. B - 1 with single blanks where there are some in Ada text
   function Line_Of_Text (U : Unit_Access; A, B : Integer) return String is
      R : Unbounded_String;
   begin
      for K in Integer'Max (A, 0) .. Integer'Min (B, Size (U)) - 1 loop
         if K > A
              and then V (U, K - 1) not in Dot | Tick | Open_Paren | Power
              and then V (U, K) not in Dot | Tick | Comma | Semicolon | Close_Paren | Power
         then
            Append (R, ' ');
         end if;
         Append (R, Units.Image (U, K));
      end loop;
      return To_String (R);
   end Line_Of_Text;

   Ellipsis : constant String := [Character'Val (16#E2#), Character'Val (16#80#), Character'Val (16#A6#)];  --  U+2026

   --  At most 60 UTF-16 units of S
   function Clipped (S : String) return String is
      Count : Natural := 0;
      Cut   : Natural := 0;
   begin
      if Unicode_Text.Units (S) <= 60 then
         return S;
      end if;
      for I in S'Range loop
         Count := Count + Unicode_Text.Units (S (I));
         exit when Count > 57;
         Cut := I;
      end loop;
      return S (S'First .. Cut) & Ellipsis;
   end Clipped;

   function Signature (R : Ref) return String is
      S : Symbol renames Sym (R).all;
      U : Unit_Access renames R.U;

      function Line (T : Token_Range) return String is (Line_Of_Text (U, T.First, T.Last));
      function Default (I : Token_Range; Is_Clipped : Boolean) return String is
        (if not Is_Set (I) then "" elsif Is_Clipped then " := " & Clipped (Line (I)) else " := " & Line (I));

      function Parameters return String is
         List : Unbounded_String;
      begin
         for I in 0 .. S.Parameters - 1 loop
            declare
               P    : constant Ref := Parameter_Of (R, I);
               Mode : constant String := Mode_Of (P);
            begin
               Append (List, (if I = 0 then " (" else "; ") & Image (P) & " : " & (if Mode = "in" then "" else Mode & " "));
               Append (List, Line (Sym (P).Subtype_Mark) & Default (Sym (P).Init, Is_Clipped => False));
            end;
         end loop;
         return To_String (List) & (if S.Parameters > 0 then ")" else "");
      end Parameters;

      --  Behind the dotted name that begins at K
      function Name_End (K : Integer) return Integer is
         E : Integer := K + 1;
      begin
         while V (U, E) = Dot loop
            E := E + 2;
         end loop;
         return E;
      end Name_End;

      Word : constant String := (if S.Is_Entry then "entry " elsif S.Is_Function then "function " else "procedure ");
      Full : constant Token_Range := (if S.Has_Full then Item_Of (R).Name else No_Range);
   begin
      case S.Kind is
         when Subprogram_Symbol =>
            return
              (if S.Is_Instance
               then Word & Image (R) & " is " & Line_Of_Text (U, S.Target - 1, Item_Of (R).B - 1)
               else Word
                    & Image (R)
                    & Parameters
                    & (if Is_Set (S.Subtype_Mark) then " return " & Line (S.Subtype_Mark) else ""));
         when Package_Symbol =>
            return
              (if S.Is_Generic then "generic " else "")
              & "package "
              & (if Is_Set (Full) then Joined (U.Tree.Source, Full.First, Full.Last) else Image (R))
              & (if S.Is_Instance then " is new " & Line_Of_Text (U, S.Target, Name_End (S.Target)) else "");
         when Type_Symbol =>
            return
              (if S.Is_Subtype then "subtype " else "type ")
              & Image (R)
              & (if not Is_Set (S.Definition)
                 then ""
                 elsif Is_Record (R)
                 then " is record " & Ellipsis
                 else " is " & Clipped (Line (S.Definition)));
         when Literal =>
            return Image (R) & " : " & Image (Ref'(U, S.Of_Type));
         when Object | Parameter | Component =>
            return
              Image (R)
              & " : "
              & (if S.Is_Constant and then S.Kind = Object and then not S.Is_Loop then "constant " else "")
              & (if S.Kind = Parameter and then Mode_Of (R) /= "in" then Mode_Of (R) & " " else "")
              & (if Is_Set (S.Subtype_Mark)
                 then Clipped (Line (S.Subtype_Mark))
                 elsif S.Is_Loop
                 then "loop parameter"
                 else "")
              & Default (S.Init, Is_Clipped => True);
         when Task_Symbol =>
            return "task " & Image (R);
         when Protected_Symbol =>
            return "protected " & Image (R);
         when Exception_Symbol =>
            return "exception " & Image (R);
         when Label_Symbol =>
            return "label " & Image (R);
      end case;
   end Signature;

   function Prose_Of (R : Ref) return String is
      U     : Unit_Access renames R.U;
      I     : constant Item := Item_Of (R);
      Prose : Unbounded_String;

      --  Without its dashes in front, without rows of them, and without white space around it
      procedure Add (C : Comment) is
         S           : constant String := Text (U, C.From, C.To);
         From        : Integer := S'First;
         To          : Integer := S'Last;
         K, E        : Integer;
         Part        : Unbounded_String;
      begin
         while From <= To and then S (From) = '-' loop
            From := From + 1;
         end loop;
         K := From;
         while K <= To loop
            E := K;
            while E <= To and then S (E) = '-' loop
               E := E + 1;
            end loop;
            if E - K < 4 then
               E := Integer'Max (E, K + 1);
               Append (Part, S (K .. E - 1));
            end if;
            K := E;
         end loop;
         declare
            P : constant String := To_String (Part);
         begin
            From := P'First;
            To := P'Last;
            while From <= To and then Unicode_Text.Space_At (P, From) > 0 loop
               From := From + Unicode_Text.Space_At (P, From);
            end loop;
            while To >= From and then Unicode_Text.Space_Before (P, To + 1) > 0 loop
               To := To - Unicode_Text.Space_Before (P, To + 1);
            end loop;
            if From <= To then
               Append (Prose, (if Length (Prose) = 0 then "" else " ") & P (From .. To));
            end if;
         end;
      end Add;

      Lead : Tokens.Slice;
   begin
      if Sym (R).Item = None then
         return "";
      end if;
      Lead := Tok (U, First_Token (I)).Lead;
      for C in reverse Lead.First + 1 .. Lead.Last - 1 loop
         if Comment_At (U, C).Blank then
            Lead.First := C;
            exit;
         end if;
      end loop;
      if Is_Main (R) and then Is_Empty (Lead) then
         --  The comment at the top of the file, ahead of the context clauses
         if Behind_Pragmas (U) < Size (U) then
            Lead := Tok (U, Behind_Pragmas (U)).Lead;
         end if;
         if Is_Empty (Lead) then
            Lead := Tok (U, 0).Lead;
         end if;
      end if;
      for C in Lead.First .. Lead.Last - 1 loop
         Add (Comment_At (U, C));
      end loop;
      for C in Tok (U, I.B - 1).Trail.First .. Tok (U, I.B - 1).Trail.Last - 1 loop
         Add (Comment_At (U, C));
      end loop;
      return To_String (Prose);
   end Prose_Of;

   function Where_Is (U : Unit_Access; Position_Unit : Natural) return String is
      Best  : Integer := None;
      Start : Integer := -1;
      Path  : Unbounded_String;
      I     : Item;
   begin
      if U.D.Main = None then
         return "";
      end if;
      for S in 0 .. U.D.Symbols.Count - 1 loop
         if U.D.Symbols.Data (S).Inside /= None
              and then S /= U.D.Main
              and then U.D.Symbols.Data (S).Item /= None
              and then U.D.Symbols.Data (S).Kind
                       in Subprogram_Symbol | Package_Symbol | Protected_Symbol | Task_Symbol
         then
            I := Item_Of ((U, S));
            if From_Unit (U, I.A) <= Position_Unit and then Position_Unit <= To_Unit (U, I.B - 1) and then I.A > Start
            then
               Best := S;
               Start := I.A;
            end if;
         end if;
      end loop;
      while Best /= None and then Best /= U.D.Main loop
         Path := "." & Image (Ref'(U, Best)) & Path;
         Best :=
           (if U.D.Symbols.Data (Best).Scope = None
            then None
            else U.D.Scopes.Data (U.D.Symbols.Data (Best).Scope).Owner);
      end loop;
      return Full_Name (U) & To_String (Path);
   end Where_Is;

   function Is_Keyword (S : String) return Boolean is
     (for some W in Tokens.Keywords => Tokens.Image (W) = Unicode_Text.Lower (S));

   --  Of the characters that Tokens takes for letters. Left out are the signs of multiplication and division, blocks of
   --  punctuation and symbols, those for private use, and pictures.
   function Is_Letter (Code : Natural) return Boolean is
     (case Code is
        when Character'Pos ('A') .. Character'Pos ('Z') | Character'Pos ('a') .. Character'Pos ('z') => True,
        when 0 .. 16#40# | 16#5B# .. 16#60# | 16#7B# .. 16#BF# | 16#D7# | 16#F7# => False,
        when 16#2000# .. 16#2BFF# | 16#3000# .. 16#3004# | 16#E000# .. 16#F8FF# | 16#1_F000# .. 16#1_FAFF# => False,
        when others => True);

   --  The character that begins at S (I), and how many bytes it has; -1 and 1 if it is not well-formed
   procedure Read (S : String; I : Positive; Code : out Integer; Length : out Positive) is
   begin
      Length :=
        (case Character'Pos (S (I)) is
           when 16#C2# .. 16#DF# => 2,
           when 16#E0# .. 16#EF# => 3,
           when 16#F0# .. 16#F4# => 4,
           when others           => 1);
      Code := (if Length = 1 then Character'Pos (S (I)) else Character'Pos (S (I)) mod 2 ** (7 - Length));
      if I + Length - 1 > S'Last
           or else (Length = 1 and then Code > 16#7F#)
           or else (for some K in I + 1 .. I + Length - 1 => Character'Pos (S (K)) not in 16#80# .. 16#BF#)
      then
         Code := -1;
         Length := 1;
         return;
      end if;
      for K in I + 1 .. I + Length - 1 loop
         Code := Code * 64 + Character'Pos (S (K)) - 16#80#;
      end loop;
   end Read;

   Underline : constant := Character'Pos ('_');

   --  A letter, a digit or an underline
   function Is_Part (Code : Integer) return Boolean is
     (Code in Character'Pos ('0') .. Character'Pos ('9') | Underline or else (Code > 0 and then Is_Letter (Code)));

   function Is_Identifier (S : String) return Boolean is
      I      : Positive := S'First;
      Before : Integer := Underline;  --  the character ahead of this one; the first one must be a letter
      Code   : Integer;
      Length : Positive;
   begin
      while I <= S'Last loop
         Read (S, I, Code, Length);
         if not Is_Part (Code)
              or else (Before = Underline and then Code = Underline)
              or else (I = S'First and then Code in Character'Pos ('0') .. Character'Pos ('9'))
         then
            return False;
         end if;
         Before := Code;
         I := I + Length;
      end loop;
      return Before /= Underline and then not Is_Keyword (S);
   end Is_Identifier;

   function Is_Word (S : String; First, Last : Positive) return Boolean is
      Start  : Natural := First - 1;
      Code   : Integer := 0;
      Length : Positive;
   begin
      while Start > S'First and then Character'Pos (S (Start)) in 16#80# .. 16#BF# loop
         Start := Start - 1;
      end loop;
      if Start >= S'First then
         Read (S, Start, Code, Length);
      end if;
      if Is_Part (Code) then
         return False;
      elsif Last < S'Last then
         Read (S, Last + 1, Code, Length);
         return not Is_Part (Code);
      end if;
      return True;
   end Is_Word;

   function Enclosing (U : Unit_Access; K : Natural) return Ref is
      Best  : Ref;
      Start : Integer := -1;
      I     : Item;
   begin
      for S in 0 .. U.D.Symbols.Count - 1 loop
         I := Item_Of ((U, S));
         if I.Kind in Subprogram_Body | Entry_Body | Task_Body
              and then K in I.A .. I.B - 1
              and then I.Begin_At <= K
              and then I.A >= Start
         then
            Best := (U, S);
            Start := I.A;
         end if;
      end loop;
      return Best;
   end Enclosing;

end Fragments;
