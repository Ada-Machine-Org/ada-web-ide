--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Unicode_Text;

package body Syntax with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors
   pragma Unevaluated_Use_Of_Old (Allow);

   use type Problem_Lists.Elements_Access;

   Syntax_Error : exception;  --  never leaves Read_Tree: Read_Items handles it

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

   subtype Closing_Words is Words range No_Word .. K_Xor;  --  a keyword or none

   --  What each token may cost: so many items, parts and problems at most
   Cost : constant := 6;

   --  Recursive descent, with P as the place. Each procedure that reads an item is called with P at its first token
   --  and leaves P behind its last one. A is where the item begins, which is ahead of P if there is a label or a word
   --  such as `overriding` in front. I is the item that was read.
   --
   --  What the proof needs besides indexes that exist: that no list gets longer than Growing allows. A token costs at
   --  most Cost items and as many parts, and P goes on by one with each. It goes back only after a syntax error at the
   --  end of the text, to the last token, because that one may belong to the list around the item that failed. Lost
   --  counts how often. It happens at most once on each level of nesting, since nothing is left to be read then.
   procedure Read_Tree
     (S        : Source;
      Items    : in out Item_Lists.List;
      Parts    : in out Part_Lists.List;
      Problems : in out Problem_Lists.List;
      First    : out Natural)
   with
     Always_Terminates,
     Pre  =>
       Is_Read (S)
         and then Item_Lists.Is_Valid (Items)
         and then Part_Lists.Is_Valid (Parts)
         and then Problem_Lists.Is_Valid (Problems)
         and then Problems.Count <= Max_Length,
     Post =>
       Is_Linked (S.List.Count, Items, Parts, First)
         and then Problem_Lists.Is_Valid (Problems)
         and then Problems.Count <= Problem_Lists.Max_Count
   is
      P     : Natural := 0;  --  the token to read next
      Depth : Natural := 0;  --  of the calls of Read_Item and of variant parts, at most Max_Depth

      Failed_At      : Integer := 0;  --  of the latest Syntax_Error
      Failed_Because : Unbounded_String;
      Failed_Missing : Boolean := False;

      Lost : Natural := 0 with Ghost;

      --  A list that is being built
      type Chain is record
         First, Last : Natural := 0;
      end record;

      --  Short names: how many tokens there are; word, kind and text of token K; is the next one the keyword W?
      function Size return Natural is (S.List.Count) with Inline;
      function V (K : Integer) return Words is (Word_At (S, K)) with Inline;
      function K_Of (K : Integer) return Kinds is (Kind_At (S, K)) with Inline;
      function Here (W : Keywords) return Boolean is (Is_Keyword (S, P, W)) with Inline;
      function Img (K : Integer) return String is (if K in 0 .. Size - 1 then Image (S, K) else "")
      with Pre => Is_Read (S), Post => Img'Result'Length <= Max_Length;

      --  Tokens A .. B - 1 as one name
      function Name_Of (R : Token_Range) return String is (Joined (S, R.First, R.Last))
      with
        Pre  => Is_Read (S) and then R.First >= 0 and then R.Last <= Size,
        Post => Name_Of'Result'First = 1 and then Name_Of'Result'Length <= Max_Length;

      -------------------------------------
      --  For the contracts below only --
      -------------------------------------

      type State is record
         P, Items, Parts, Problems, Lost, Depth : Natural;
      end record
      with Ghost;
      function Now return State is (P, Items.Count, Parts.Count, Problems.Count, Lost, Depth)
      with Ghost;

      --  Holds everywhere
      function Is_Sound return Boolean is
        (Is_Read (S)
           and then Is_Linked (Size, Items, Parts, 0)
           and then Problem_Lists.Is_Valid (Problems)
           and then Lost <= Max_Depth + 1)
      with Ghost;

      --  Is there room in the lists for all that is still to come?
      function Has_Room return Boolean is
        (P <= Size + 1
           and then Items.Count <= 1 + Cost * (P + Lost)
           and then Parts.Count <= 1 + Cost * (P + Lost)
           and then Problems.Count <= Max_Length + Cost * (P + Lost)
           and then (Lost = 0 or else P >= Size - 1))
      with Ghost, Pre => Size <= Max_Length and then Lost <= Max_Depth + 1;

      function Is_Ready return Boolean is (Is_Sound and then Has_Room and then Depth <= Max_Depth) with Ghost;

      --  What was added since X, up to token Upto; Extra on top
      function Is_Paid (X : State; Upto, Extra : Integer) return Boolean is
        (Lost >= X.Lost
           and then Items.Count in X.Items .. X.Items + Cost * (Upto - X.P + (Lost - X.Lost)) + Extra
           and then Parts.Count in X.Parts .. X.Parts + Cost * (Upto - X.P + (Lost - X.Lost)) + Extra
           and then Problems.Count in X.Problems .. X.Problems + Cost * (Upto - X.P + (Lost - X.Lost)) + Extra
           and then Lost <= Integer'Max (X.Lost, Max_Depth + 1 - X.Depth)
           and then (if X.P >= Size - 1 then Lost = X.Lost))
      with
        Ghost,
        Pre =>
          Upto in 0 .. Max_Length + 2
            and then X.P <= Max_Length + 2
            and then Extra in -Cost .. Cost
            and then Lost <= Max_Depth + 1
            and then X.Lost <= Max_Depth + 1
            and then X.Depth <= Max_Depth
            and then X.Items <= Item_Lists.Max_Count
            and then X.Parts <= Part_Lists.Max_Count
            and then X.Problems <= Problem_Lists.Max_Count;

      --  After a procedure that began in state X
      function Is_Done (X : State; Extra : Integer := 0) return Boolean is
        (Is_Sound
           and then Depth = X.Depth
           and then P in X.P .. Size
           and then (Lost = 0 or else P >= Size - 1)
           and then Is_Paid (X, P, Extra))
      with
        Ghost,
        Pre =>
          Extra in -Cost .. Cost
            and then X.P <= Max_Length + 2
            and then X.Lost <= Max_Depth + 1
            and then X.Depth <= Max_Depth
            and then X.Items <= Item_Lists.Max_Count
            and then X.Parts <= Part_Lists.Max_Count
            and then X.Problems <= Problem_Lists.Max_Count;

      --  After a syntax error in it. Is_Item: it had to read a whole item, which has one token at least.
      function Has_Failed (X : State; Is_Item : Boolean := True) return Boolean is
        (Is_Sound
           and then Failed_At in Integer'Min (X.P, Size - 1) .. Size - 1
           and then (Lost = 0 or else Failed_At = Size - 1)
           and then Is_Paid
             (X,
              Integer'Max (X.P + Boolean'Pos (Is_Item), (if Failed_At = Size - 1 then Size else Failed_At)),
              (if Is_Item then -2 else 1)))
      with
        Ghost,
        Pre =>
          X.P <= Max_Length + 1
            and then X.Lost <= Max_Depth + 1
            and then X.Depth <= Max_Depth
            and then X.Items <= Item_Lists.Max_Count
            and then X.Parts <= Part_Lists.Max_Count
            and then X.Problems <= Problem_Lists.Max_Count;

      --  A syntax error at token K, or at the last one if K is behind it. A message that begins with "missing" is
      --  about the place behind that token.
      procedure Fail (Message : String; K : Integer)
      with
        Always_Terminates,
        Pre               => Message'Length <= 3 * Max_Length,
        Post              => False,
        Exceptional_Cases => (Syntax_Error => Failed_At = Integer'Min (K, Size - 1))
      is
      begin
         Failed_At := Integer'Min (K, Size - 1);
         Failed_Because := To_Unbounded_String (Message);
         Failed_Missing := Message'Length >= 7 and then Message (Message'First .. Message'First + 6) = "missing";
         raise Syntax_Error;
      end Fail;
      procedure Fail (Message : String)
      with
        Always_Terminates,
        Pre               => Message'Length <= 3 * Max_Length,
        Post              => False,
        Exceptional_Cases => (Syntax_Error => Failed_At = Integer'Min (P, Size - 1))
      is
      begin
         Fail (Message, P);
      end Fail;

      ----------------------------
      --  Building items, parts --
      ----------------------------

      procedure New_Item (Kind : Item_Kinds; A : Natural; B : Natural := 0; I : out Positive)
      with
        Always_Terminates,
        Pre  => Is_Sound and then A < Size and then B <= Size and then Items.Count < Item_Lists.Max_Count,
        Post => Is_Sound and then I = Items.Count - 1 and then Items.Count = Items.Count'Old + 1
      is
      begin
         I := Items.Count;
         Item_Lists.Append (Items, (Kind => Kind, A => A, B => B, others => <>));
      end New_Item;

      procedure Add_Part (I : Positive; Value : Part)
      with
        Always_Terminates,
        Pre  =>
          Is_Sound
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then Value.Next = 0
            and then Is_Part (Size, Items.Count, 1, Value),
        Post => Is_Sound and then Items.Count = Items.Count'Old and then Parts.Count = Parts.Count'Old + 1
      is
         Id : constant Natural := Parts.Count;
      begin
         Part_Lists.Append (Parts, Value);
         if Items.Data (I).Last_Part = 0 then
            Items.Data (I).Parts := Id;
         else
            Parts.Data (Items.Data (I).Last_Part).Next := Id;
         end if;
         Items.Data (I).Last_Part := Id;
      end Add_Part;

      procedure Add_Line (I : Positive; A, B : Natural; Indent : Natural := 0; Is_Arm : Boolean := False)
      with
        Always_Terminates,
        Pre  =>
          Is_Sound
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then A < Size
            and then B in 1 .. Size
            and then Indent <= Max_Indent,
        Post => Is_Sound and then Items.Count = Items.Count'Old and then Parts.Count = Parts.Count'Old + 1
      is
      begin
         Add_Part (I, (Line => (A, B), Indent => Indent, Is_Arm => Is_Arm, others => <>));
      end Add_Line;

      procedure Add_List (I : Positive; First : Natural; Indent : Natural; Role : Roles := No_Role)
      with
        Always_Terminates,
        Pre  =>
          Is_Sound
            and then I < Items.Count
            and then First < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then Indent <= Max_Indent,
        Post => Is_Sound and then Items.Count = Items.Count'Old and then Parts.Count = Parts.Count'Old + 1
      is
      begin
         Add_Part (I, (Is_List => True, First => First, Indent => Indent, Role => Role, others => <>));
      end Add_List;

      --  A part ahead of the others, of which there must be some
      procedure Put_First (I : Positive; Value : Part)
      with
        Always_Terminates,
        Pre  =>
          Is_Sound
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then Value.Next = 0
            and then Is_Part (Size, Items.Count, 1, Value),
        Post => Is_Sound and then Items.Count = Items.Count'Old and then Parts.Count = Parts.Count'Old + 1
      is
         Id : constant Natural := Parts.Count;
      begin
         Part_Lists.Append (Parts, Value);
         Parts.Data (Id).Next := Items.Data (I).Parts;
         Items.Data (I).Parts := Id;
      end Put_First;

      procedure Link (C : in out Chain; I : Positive)
      with
        Always_Terminates,
        Pre  => Is_Sound and then I < Items.Count and then C.First < Items.Count and then C.Last < Items.Count,
        Post =>
          Is_Sound and then Items.Count = Items.Count'Old and then C.First < Items.Count and then C.Last < Items.Count
      is
      begin
         if C.Last = 0 then
            C.First := I;
         else
            Items.Data (C.Last).Next := I;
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
      procedure Scan
        (K         : Natural;
         Plain, Kw : Word_Set;
         What      : String;
         Not_After : Words := No_Word;
         Found     : out Natural)
      with
        Always_Terminates,
        Pre               => Is_Read (S) and then What'Length <= 100,
        Post              => Found in K .. Size - 1,
        Exceptional_Cases => (Syntax_Error => Failed_At in Integer'Min (K, Size - 1) .. Size - 1)
      is
         D : Integer := 0;
      begin
         Found := K;
         for I in K .. Size - 1 loop
            pragma Loop_Invariant (D in 0 .. I - K);
            declare
               X : Token renames S.List.Data (I);
            begin
               if D = 0
                    and then (Plain (X.Word)
                                or else (Kw (X.Word)
                                           and then X.Kind = Keyword
                                           and then (Not_After = No_Word or else V (I - 1) /= Not_After)))
               then
                  Found := I;
                  return;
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

      procedure Semi (K : Natural; Found : out Natural)
      with
        Always_Terminates,
        Pre               => Is_Read (S),
        Post              => Found in K .. Size - 1,
        Exceptional_Cases => (Syntax_Error => Failed_At in Integer'Min (K, Size - 1) .. Size - 1)
      is
      begin
         Scan (K, Semicolons, No_Words, """;""", Found => Found);
      end Semi;

      --  An item that is one line, up to token Last
      procedure Simple (Kind : Item_Kinds; A, Last : Natural; I : out Positive)
      with
        Always_Terminates,
        Pre  =>
          Is_Sound
            and then A < Size
            and then Last < Size
            and then P <= Last
            and then Items.Count < Item_Lists.Max_Count
            and then Parts.Count < Part_Lists.Max_Count,
        Post =>
          Is_Sound
            and then P = Last + 1
            and then I < Items.Count
            and then Items.Count = Items.Count'Old + 1
            and then Parts.Count = Parts.Count'Old + 1
      is
      begin
         New_Item (Kind, A, Last + 1, I);
         P := Last + 1;
         Add_Line (I, A, P);
      end Simple;

      --  The same up to the next semicolon from token From on
      procedure Simple_From (Kind : Item_Kinds; A, From : Natural; I : out Positive)
      with
        Always_Terminates,
        Pre               => Is_Ready and then P < Size and then A <= P and then From >= P,
        Post              => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases => (Syntax_Error => Has_Failed (Now'Old))
      is
         Last : Natural;
      begin
         Semi (From, Last);
         Simple (Kind, A, Last, I);
      end Simple_From;

      function Same_Name (A, B : String) return Boolean is (Unicode_Text.Lower (A) = Unicode_Text.Lower (B))
      with Pre => A'Length <= Max_Length and then B'Length <= Max_Length;

      --  `end [name] ;` or `end if;`, the last part of item I.
      --  Word is what has to follow `end`, or No_Word. Name is what may follow; if it is given, another name is an
      --  error, and if it is "", any name is accepted. Opener is the token that is closed, for the message.
      procedure Closing (I : Positive; Word : Closing_Words; Name : String; Opener : Integer)
      with
        Always_Terminates,
        Pre               =>
          Is_Sound
            and then P in 1 .. Size
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then Name'Length <= Max_Length,
        Post              =>
          Is_Sound
            and then P in P'Old + 1 .. Size
            and then Items.Count = Items.Count'Old
            and then Parts.Count = Parts.Count'Old + 1,
        Exceptional_Cases =>
          (Syntax_Error =>
             Is_Sound and then Failed_At in Integer'Min (P'Old, Size - 1) .. Size - 1 and then Now = (Now'Old with delta P => P))
      is
         A        : constant Natural := P;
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
               pragma Loop_Invariant (P in End_Name.First .. Size - 1);
               pragma Loop_Variant (Increases => P);
               P := P + 1;
            end loop;
            End_Name.Last := P;
            if Name /= "" and then not Same_Name (Name_Of (End_Name), Name) then
               Fail ("""end " & Name & ";"" expected", End_Name.First);
            end if;
         end if;
         if Word = K_Record and then Here (K_With) then
            Semi (P, P);
         end if;
         if V (P) /= Semicolon then
            Fail ("missing "";""", Integer'Max (P - 1, A));
         end if;
         P := P + 1;
         Add_Part (I, (Line => (A, P), Closes => True, End_Name => End_Name, others => <>));
      end Closing;

      --  Any item, chosen by its first token
      procedure Read_Item (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 1),
        Pre                => Is_Ready and then P < Size,
        Post               =>
          Is_Done (Now'Old)
            and then P > P'Old
            and then I < Items.Count
            and then Lost <= Integer'Max (Lost'Old, Max_Depth - Depth'Old),
        Exceptional_Cases  =>
          (Syntax_Error => Has_Failed (Now'Old) and then Lost <= Integer'Max (Lost'Old, Max_Depth - Depth'Old));

      --  Items up to a keyword of Stops at the beginning of one, or the end of the text; First is the first of them,
      --  or 0. Whoever calls it looks at which keyword stands there.
      --
      --  This is also where parsing goes on after a syntax error. The item that failed becomes one of kind Error, which
      --  reaches behind the next semicolon after the failure, or up to a keyword of Stops ahead of that. It always has
      --  at least one token, so the loop ends. The innermost list handles the error, so what is around it is still
      --  read. Items made for the part that failed stay in Items, but nothing refers to them.
      procedure Read_Items (Stops : Word_Set; First : out Natural)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 2),
        Pre                => Is_Ready and then P <= Size,
        Post               => Is_Done (Now'Old) and then First < Items.Count
      is
         List  : Chain;
         I     : Positive;
         Start : constant State := Now with Ghost;
      begin
         while P < Size loop
            pragma Loop_Invariant (Is_Done (Start));
            pragma Loop_Invariant (List.First < Items.Count and then List.Last < Items.Count);
            pragma Loop_Variant (Increases => P);
            exit when K_Of (P) = Keyword and then Stops (V (P));
            declare
               At_Token : constant Natural := P;
               Outside  : constant Natural := Depth;
            begin
               Read_Item (I);
               Link (List, I);
            exception
               when Syntax_Error =>
                  Depth := Outside;
                  declare
                     From : constant Natural := S.List.Data (Failed_At).At_Unit;
                  begin
                     Report
                       (Problems,
                        From,
                        From + S.List.Data (Failed_At).Length,
                        To_String (Failed_Because),
                        After => Failed_Missing,
                        By_Parser => True);
                  end;

                  --  Resynchronise after the next semicolon that follows the failure.
                  P := Integer'Max (Failed_At, At_Token);
                  while P < Size
                          and then V (P) /= Semicolon
                          and then not (P > At_Token and then K_Of (P) = Keyword and then Stops (V (P)))
                  loop
                     pragma Loop_Invariant (P in Integer'Max (Failed_At, At_Token) .. Size - 1);
                     pragma Loop_Variant (Increases => P);
                     P := P + 1;
                  end loop;
                  if V (P) = Semicolon then
                     P := P + 1;
                  end if;
                  if P = At_Token then
                     P := P + 1;
                  end if;
                  Lost := Lost + (if P = Size - 1 and then Failed_At = P then 1 else 0);
                  New_Item (Error, At_Token, P, I);
                  Add_Line (I, At_Token, P);
                  Link (List, I);
            end;
         end loop;
         First := List.First;
      end Read_Items;

      --  The same as a part of item I
      procedure Add_Items (I : Positive; Stops : Word_Set; Indent : Natural; Role : Roles := No_Role)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 3),
        Pre                => Is_Ready and then P <= Size and then I < Items.Count and then Indent <= Max_Indent,
        Post               => Is_Done (Now'Old, Extra => 1)
      is
         First : Natural;
      begin
         Read_Items (Stops, First);
         Add_List (I, First, Indent, Role);
      end Add_Items;

      --  A keyword on a line of its own, such as begin or else
      procedure Keyword_Line (I : Positive)
      with
        Always_Terminates,
        Pre  => Is_Sound and then P < Size and then I < Items.Count and then Parts.Count < Part_Lists.Max_Count,
        Post =>
          Is_Sound
            and then P = P'Old + 1
            and then Items.Count = Items.Count'Old
            and then Parts.Count = Parts.Count'Old + 1
      is
      begin
         Add_Line (I, P, P + 1);
         P := P + 1;
      end Keyword_Line;

      --  A line of item I from token A on, up to one of Plain or the keyword Kw, which What names
      procedure Line_To
        (I         : Positive;
         A         : Natural;
         Plain, Kw : Word_Set;
         What      : String;
         Not_After : Words := No_Word;
         Indent    : Natural := 0;
         Is_Arm    : Boolean := False)
      with
        Always_Terminates,
        Pre               =>
          Is_Sound
            and then P <= Size
            and then A < Size
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then What'Length <= 100
            and then Indent <= Max_Indent,
        Post              =>
          Is_Sound
            and then P in P'Old + 1 .. Size
            and then Items.Count = Items.Count'Old
            and then Parts.Count = Parts.Count'Old + 1,
        Exceptional_Cases =>
          (Syntax_Error =>
             Is_Sound and then Failed_At in Integer'Min (P'Old, Size - 1) .. Size - 1 and then Now = Now'Old)
      is
         K : Natural;
      begin
         Scan (P, Plain, Kw, What, Not_After, K);
         P := K + 1;
         Add_Line (I, A, P, Indent, Is_Arm);
      end Line_To;

      --  `when ... =>` at P
      procedure Arm_Line (I : Positive; Indent : Natural; Is_Arm : Boolean := True)
      with
        Always_Terminates,
        Pre               =>
          Is_Sound
            and then P < Size
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count
            and then Indent <= Max_Indent,
        Post              =>
          Is_Sound
            and then P in P'Old + 2 .. Size
            and then Items.Count = Items.Count'Old
            and then Parts.Count = Parts.Count'Old + 1,
        Exceptional_Cases =>
          (Syntax_Error =>
             Is_Sound and then Failed_At in P'Old .. Size - 1 and then Now = (Now'Old with delta P => P'Old + 1))
      is
         A : constant Natural := P;
      begin
         P := P + 1;
         Line_To (I, A, Arrows, No_Words, """=>""", Indent => Indent, Is_Arm => Is_Arm);
      end Arm_Line;

      --  Lines `when ... =>`, each with its statements
      procedure Arms (I : Positive; Indent : Natural)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 4),
        Pre                => Is_Ready and then P <= Size and then I < Items.Count and then Indent < Max_Indent,
        Post               => Is_Done (Now'Old),
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old, Is_Item => False))
      is
         Start : constant State := Now with Ghost;
      begin
         if not Here (K_When) and then not Here (K_End) then
            Fail ("""when"" expected");
         end if;
         while Here (K_When) loop
            pragma Loop_Invariant (Is_Done (Start));
            pragma Loop_Variant (Increases => P);
            Arm_Line (I, Indent);
            Add_Items (I, Statement_End, Indent + 1);
         end loop;
      end Arms;

      --  Statements with an optional exception part
      procedure Handled (I : Positive; Role : Roles)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 5),
        Pre                => Is_Ready and then P <= Size and then I < Items.Count,
        Post               => Is_Done (Now'Old, Extra => 1),
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old, Is_Item => False))
      is
      begin
         Add_Items (I, Statement_End, 1, Role);
         if Here (K_Exception) then
            Keyword_Line (I);
            Arms (I, 1);
         end if;
      end Handled;

      --  A.B.C from token From on; Last is the token behind it
      procedure Qualified (From : Natural; Last : out Natural)
      with
        Always_Terminates,
        Pre               => Is_Read (S) and then From <= Size + 2,
        Post              => Last in From + 1 .. Size,
        Exceptional_Cases => (Syntax_Error => Failed_At = Integer'Min (From, Size - 1))
      is
      begin
         if K_Of (From) not in Identifier | Text then
            Fail ("identifier expected", From);
         end if;
         Last := From + 1;
         while V (Last) = Dot and then K_Of (Last + 1) in Identifier | Text loop
            pragma Loop_Invariant (Last in From + 1 .. Size - 1);
            pragma Loop_Variant (Increases => Last);
            Last := Last + 2;
         end loop;
      end Qualified;

      --  The components of record I up to `end`, or up to `when` in a variant, whose own variant parts are nested.
      procedure Components (I : Positive; Indent : Natural)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 4),
        Pre                => Is_Ready and then P <= Size and then I < Items.Count and then Indent <= Max_Indent,
        Post               => Is_Done (Now'Old, Extra => 1),
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old, Is_Item => False))
      is
         Start : constant State := Now with Ghost;
         Run   : Natural;
         A     : Natural;
         X     : Positive;
      begin
         loop
            pragma Loop_Invariant (Is_Done (Start));
            pragma Loop_Variant (Increases => P);
            Read_Items ([K_End | K_Case | K_When => True, others => False], Run);
            if Run /= 0 then
               Add_List (I, Run, Indent);
            end if;
            exit when not Here (K_Case);
            A := P;
            New_Item (Variant, A, I => X);
            if Depth = Max_Depth then
               Fail ("nested too deeply");
            end if;
            Depth := Depth + 1;
            P := P + 1;
            Line_To (X, A, Only (K_Is), No_Words, """is""");
            declare
               Head : constant State := Now with Ghost;
            begin
               while Here (K_When) loop
                  pragma Loop_Invariant (Is_Done (Head));
                  pragma Loop_Variant (Increases => P);
                  Arm_Line (X, 1);
                  Components (X, 2);
               end loop;
            end;
            Closing (X, K_Case, "", A);
            Items.Data (X).B := P;
            Add_List (I, X, Indent);
            Depth := Depth - 1;
         end loop;
      end Components;

      Is_Or_Renames : constant Word_Set := [K_Is | K_Renames => True, others => False];

      procedure Read_Package (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Is_Body : Boolean;
         Name    : Token_Range;
         K, Last : Natural;
      begin
         P := P + 1;
         Is_Body := Here (K_Body);
         if Is_Body then
            P := P + 1;
         end if;
         Qualified (P, Last);
         Name := (P, Last);
         Scan (Last, Semicolons, Is_Or_Renames, """is""", Found => K);
         if V (K) = K_Renames or else (V (K) = K_Is and then V (K + 1) in K_New | K_Separate) then
            Semi (K + 1, Last);
            Simple
              ((if V (K) = K_Renames then Renaming elsif V (K + 1) = K_New then Instance else Stub), A, Last, I);
            Items.Data (I).Name := Name;
            Items.Data (I).What := A;
            return;
         end if;
         if V (K) = Semicolon then
            Fail ("missing ""is""", K);
         end if;
         New_Item ((if Is_Body then Package_Body else Package_Spec), A, I => I);
         Items.Data (I).Name := Name;
         Add_Line (I, A, K + 1);
         P := K + 1;
         Add_Items (I, (if Is_Body then Begin_Or_End else Private_Or_End), 1, Declarations);
         if not Is_Body and then Here (K_Private) then
            Keyword_Line (I);
            Add_Items (I, At_End, 1, Private_Part);
         end if;
         if Is_Body and then Here (K_Begin) then
            Keyword_Line (I);
            Handled (I, Statements);
         end if;
         Closing (I, No_Word, Name_Of (Name), A);
         Items.Data (I).B := P;
      end Read_Package;

      --  A body with declarations and statements; Is_At is the word is, Name what may follow its end.
      procedure Read_Body (A, Is_At : Natural; Kind : Item_Kinds; Name : String; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                =>
          Is_Ready
            and then P < Size
            and then A <= P
            and then Is_At in P .. Size - 1
            and then Name'Length <= Max_Length,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Begin_At : Natural;
         End_At   : Natural;
      begin
         New_Item (Kind, A, I => I);
         Add_Line (I, A, Is_At + 1);
         P := Is_At + 1;
         Add_Items (I, Begin_Or_End, 1, Declarations);
         if not Here (K_Begin) then
            Fail ("missing ""begin"" for """ & Name & """", Integer'Min (P, Size - 1));
         end if;
         Begin_At := P;
         Keyword_Line (I);
         Handled (I, Statements);
         End_At := P;
         Closing (I, No_Word, Name, A);
         Items.Data (I).B := P;
         Items.Data (I).Is_At := Is_At;
         Items.Data (I).Begin_At := Begin_At;
         Items.Data (I).End_At := End_At;
      end Read_Body;

      --  P can be behind the end of the text, after `not`.
      procedure Read_Subprogram (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then A < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         What    : constant Natural := P;
         Name    : Token_Range;
         K, Last : Natural;
      begin
         P := P + 1;
         Qualified (P, Last);
         Name := (P, Last);
         Scan (Last, Semicolons, Is_Or_Renames, """;"" or ""is""", Found => K);
         if V (K) = Semicolon then
            Simple (Subprogram, A, K, I);
         elsif V (K) = K_Renames then
            Simple_From (Subprogram, A, K + 1, I);
            Items.Data (I).Is_Renaming := True;
         elsif V (K + 1) in Open_Paren | K_New | K_Abstract | K_Separate | Box
                 or else (V (K + 1) = K_Null and then V (K + 2) in Semicolon | K_With)
         then
            Simple_From
              ((case V (K + 1) is when K_New => Instance, when K_Separate => Stub, when others => Subprogram),
               A,
               K + 1,
               I);
            Items.Data (I).Is_Complete := V (K + 1) in Open_Paren | K_Null;
         else
            Read_Body (A, K, Subprogram_Body, Name_Of (Name), I);
         end if;
         Items.Data (I).Name := Name;
         Items.Data (I).What := What;
      end Read_Subprogram;

      --  Task and protected
      procedure Read_Concurrent (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         What             : constant Natural := P;
         Is_Task          : constant Boolean := Here (K_Task);
         Is_Body, Is_Type : Boolean;
         Name             : Token_Range;
         K, Last          : Natural;
      begin
         P := P + 1;
         Is_Body := Here (K_Body);
         Is_Type := Here (K_Type);
         if Is_Body or else Is_Type then
            P := P + 1;
         end if;
         Qualified (P, Last);
         Name := (P, Last);
         Scan (Last, Semicolons, Only (K_Is), """;"" or ""is""", Found => K);
         if V (K) = Semicolon then
            Simple ((if Is_Task then Task_Unit else Protected_Unit), A, K, I);
         elsif V (K + 1) = K_Separate then
            Simple_From (Stub, A, K + 1, I);
         elsif Is_Body and then Is_Task then
            Read_Body (A, K, Task_Body, Name_Of (Name), I);
         else
            New_Item
              ((if Is_Body then Protected_Body elsif Is_Task then Task_Unit else Protected_Unit), A, I => I);
            Add_Line (I, A, K + 1);
            P := K + 1;
            Add_Items (I, Private_Or_End, 1, Declarations);
            if Here (K_Private) then
               Keyword_Line (I);
               Add_Items (I, At_End, 1, Private_Part);
            end if;
            Closing (I, No_Word, Name_Of (Name), A);
            Items.Data (I).B := P;
         end if;
         Items.Data (I).Name := Name;
         Items.Data (I).What := What;
         Items.Data (I).Is_Type := Is_Type;
         Items.Data (I).Is_Concurrent := True;
      end Read_Concurrent;

      --  Statements that contain others. A is where the line starts: at the label, if there is one, and Name is this
      --  label or "".

      --  The line of item I from token A to Word, which ends the condition or the like. A `then` after `and` does not.
      procedure Head (I : Positive; A : Natural; Word : Keywords)
      with
        Always_Terminates,
        Pre               =>
          Is_Sound
            and then P <= Size
            and then A < Size
            and then I < Items.Count
            and then Parts.Count < Part_Lists.Max_Count,
        Post              =>
          Is_Sound
            and then P in P'Old + 1 .. Size
            and then Items.Count = Items.Count'Old
            and then Parts.Count = Parts.Count'Old + 1,
        Exceptional_Cases =>
          (Syntax_Error =>
             Is_Sound and then Failed_At in Integer'Min (P'Old, Size - 1) .. Size - 1 and then Now = Now'Old)
      is
      begin
         Line_To
           (I,
            A,
            No_Words,
            Only (Word),
            """" & Image (Word) & """",
            Not_After => (if Word = K_Then then K_And else No_Word));
      end Head;

      procedure Read_If (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
         Start  : constant State := Now with Ghost;
         K      : Natural;
      begin
         New_Item (If_Stmt, A, I => I);
         P := P + 1;
         Head (I, A, K_Then);
         Add_Items (I, Statement_End, 1);
         while Here (K_Elsif) loop
            pragma Loop_Invariant (Is_Done (Start, Extra => -4) and then P > Start.P and then I < Items.Count);
            pragma Loop_Variant (Increases => P);
            K := P;
            P := P + 1;
            Head (I, K, K_Then);
            Add_Items (I, Statement_End, 1);
         end loop;
         if Here (K_Else) then
            Keyword_Line (I);
            Add_Items (I, Statement_End, 1);
         end if;
         Closing (I, K_If, "", Opener);
         Items.Data (I).B := P;
      end Read_If;

      procedure Read_Case (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
      begin
         New_Item (Case_Stmt, A, I => I);
         P := P + 1;
         Head (I, A, K_Is);
         Arms (I, 1);
         Closing (I, K_Case, "", Opener);
         Items.Data (I).B := P;
      end Read_Case;

      procedure Read_Loop (A : Natural; Name : String; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P and then Name'Length <= Max_Length,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
         Last   : Natural;
      begin
         New_Item
           ((case V (P) is when K_Loop => Loop_Stmt, when K_While => While_Stmt, when others => For_Stmt), A, I => I);
         Head (I, A, K_Loop);
         Last := P;
         Add_Items (I, Statement_End, 1);
         Closing (I, K_Loop, Name, Opener);
         Items.Data (I).Head := (A, Last);
         Items.Data (I).B := P;
      end Read_Loop;

      procedure Read_Block (A : Natural; Name : String; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P and then Name'Length <= Max_Length,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
         From   : Natural := A;  --  the line of begin
      begin
         New_Item (Block_Stmt, A, I => I);
         if Here (K_Declare) then
            P := P + 1;
            Add_Line (I, A, P);
            Add_Items (I, Begin_Or_End, 1, Declarations);
            if not Here (K_Begin) then
               Fail ("missing ""begin""");
            end if;
            From := P;
         end if;
         Add_Line (I, From, P + 1);
         P := P + 1;
         Handled (I, Statements);
         Closing (I, No_Word, Name, Opener);
         Items.Data (I).B := P;
      end Read_Block;

      procedure Read_Accept (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
         K      : Natural;
      begin
         Scan (P + 1, Semicolons, Only (K_Do), """;""", Found => K);
         if V (K) = Semicolon then
            Simple (Accept_Stmt, A, K, I);
            return;
         end if;
         New_Item (Accept_Stmt, A, I => I);
         Add_Line (I, A, K + 1);
         P := K + 1;
         Handled (I, No_Role);
         Closing (I, No_Word, Img (Opener + 1), Opener);
         Items.Data (I).B := P;
      end Read_Accept;

      procedure Read_Select (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 6),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         Opener : constant Natural := P;
         Start  : constant State := Now with Ghost;
         K      : Natural;
      begin
         New_Item (Select_Stmt, A, I => I);
         P := P + 1;
         Add_Line (I, A, P);
         loop
            pragma Loop_Invariant (Is_Done (Start, Extra => -4) and then P > Start.P and then I < Items.Count);
            pragma Loop_Variant (Increases => P);
            if Here (K_When) then
               Arm_Line (I, 1, Is_Arm => False);
            end if;
            Add_Items (I, Statement_End, 1);
            if Here (K_Or) or else Here (K_Else) then
               Keyword_Line (I);
            elsif Here (K_Then) then
               --  `then abort`; the text may end after `then`.
               K := P;
               P := Integer'Min (P + 2, Size);
               Add_Line (I, K, P);
            else
               exit;
            end if;
         end loop;
         Closing (I, K_Select, "", Opener);
         Items.Data (I).B := P;
      end Read_Select;

      procedure Read_Compound (A : Natural; Name : String; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size and then A <= P and then Name'Length <= Max_Length,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
      begin
         case V (P) is
            when K_If =>
               Read_If (A, I);
            when K_Case =>
               Read_Case (A, I);
            when K_Loop | K_While | K_For =>
               Read_Loop (A, Name, I);
            when K_Declare | K_Begin =>
               Read_Block (A, Name, I);
            when K_Accept =>
               Read_Accept (A, I);
            when others =>
               Read_Select (A, I);
         end case;
      end Read_Compound;

      --  The item is that of the unit. The word generic and the formals become its first two parts.
      procedure Read_Generic (A : Natural; I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size and then A <= P,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         List  : Chain;
         Last  : Natural;
         Start : constant State := Now with Ghost;

         --  Formals may contain procedure, package, function and type
         procedure Find_End (Last : out Natural)
         with
           Always_Terminates,
           Pre               => Is_Read (S) and then P < Size,
           Post              => Last in P .. Size - 1,
           Exceptional_Cases => (Syntax_Error => Failed_At = Size - 1)
         is
            D : Integer := 0;
         begin
            Last := P;
            for K in P .. Size - 1 loop
               pragma Loop_Invariant (D in P - K .. K - P);
               case V (K) is
                  when Open_Paren =>
                     D := D + 1;
                  when Close_Paren =>
                     D := D - 1;
                  when Semicolon =>
                     if D = 0 then
                        Last := K;
                        return;
                     end if;
                  when others =>
                     null;
               end case;
            end loop;
            Fail ("missing "";""", Size - 1);
         end Find_End;
      begin
         P := P + 1;
         while P < Size and then V (P) not in K_Package | K_Procedure | K_Function loop
            pragma Loop_Invariant (Is_Done (Start, Extra => -6) and then P > Start.P);
            pragma Loop_Invariant (List.First < Items.Count and then List.Last < Items.Count);
            pragma Loop_Variant (Increases => P);
            if not (Here (K_With)
                      or else Here (K_Type)
                      or else Here (K_Pragma)
                      or else Here (K_Use)
                      or else K_Of (P) = Identifier)
            then
               Fail ("generic formal expected");
            end if;
            Find_End (Last);
            Simple ((if Here (K_With) or else Here (K_Type) then Formal else Plain), P, Last, I);
            Link (List, I);
         end loop;
         if P >= Size then
            Fail ("missing ""package"", ""procedure"" or ""function""", Size - 1);
         end if;
         Read_Item (I);
         Items.Data (I).Is_Generic := True;
         Items.Data (I).Generic_At := A;
         Items.Data (I).Start := A;
         Put_First (I, (Is_List => True, First => List.First, Role => Formals, Indent => 1, others => <>));
         Put_First (I, (Line => (A, A + 1), others => <>));
      end Read_Generic;

      --  `for`: a loop or a representation clause
      procedure Read_For (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 8),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural := P + 1;
      begin
         while K < Size and then V (K) not in K_In | K_Of | K_Use | K_Loop | Semicolon loop
            pragma Loop_Invariant (K in P + 1 .. Size - 1);
            pragma Loop_Variant (Increases => K);
            K := K + 1;
         end loop;
         if V (K) /= K_Use then
            Read_Loop (A, "", I);
         elsif V (K + 1) /= K_Record then
            Simple_From (Rep, A, A + 1, I);
         else
            New_Item (Rep, A, I => I);
            P := K + 2;
            if Here (K_At) then
               Semi (P, P);
               P := P + 1;
            end if;
            Add_Line (I, A, P);
            Add_Items (I, At_End, 1);
            Closing (I, K_Record, "", A);
            Items.Data (I).B := P;
         end if;
      end Read_For;

      procedure Read_Entry (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural;
      begin
         Scan (P + 1, Semicolons, Only (K_Is), """;""", Found => K);
         if V (K) = Semicolon then
            Simple (Entry_Spec, A, K, I);
         else
            Read_Body (A, K, Entry_Body, Img (A + 1), I);
         end if;
      end Read_Entry;

      procedure Read_Type (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural;
      begin
         Scan (P + 1, Semicolons, Only (K_Record), """;""", Not_After => K_Null, Found => K);
         if V (K) = Semicolon then
            Simple (Type_Decl, A, K, I);
            return;
         end if;
         New_Item (Type_Decl, A, I => I);
         Add_Line (I, A, K + 1);
         P := K + 1;
         Components (I, 1);
         Closing (I, K_Record, "", A);
         Items.Data (I).B := P;
      end Read_Type;

      procedure Read_Return (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural;
      begin
         Scan (P + 1, Semicolons, Only (K_Do), """;""", Found => K);
         if V (K) = Semicolon then
            Simple (Return_Stmt, A, K, I);
            return;
         end if;
         New_Item (Return_Stmt, A, I => I);
         Add_Line (I, A, K + 1);
         P := K + 1;
         Handled (I, No_Role);
         Closing (I, K_Return, "", A);
         Items.Data (I).B := P;
      end Read_Return;

      --  `separate (...)` ahead of a unit
      procedure Read_Separate (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural;
      begin
         Scan (P + 1, No_Words, [Keywords => True, others => False], "unit", Found => K);
         P := K;
         Read_Item (I);
         Items.Data (I).Start := A;
         Put_First (I, (Line => (A, K), others => <>));
      end Read_Separate;

      --  `private` ahead of a with clause or a child unit
      procedure Read_Private (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 7),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         First : Natural;
      begin
         if V (P + 1) not in K_Package | K_Procedure | K_Function | K_Generic then
            Simple_From (With_Clause, A, A + 1, I);
            return;
         end if;
         P := P + 1;
         Read_Item (I);
         Items.Data (I).A := A;
         if Items.Data (I).Start >= 0 then
            Items.Data (I).Start := A;
         end if;
         First := Items.Data (I).Parts;
         if not Parts.Data (First).Is_List then
            Parts.Data (First).Line.First := A;
         end if;
      end Read_Private;

      --  Without the check of the depth
      procedure Read_One (I : out Positive)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => Max_Depth + 1 - Depth, Decreases => 9),
        Pre                => Is_Ready and then P < Size,
        Post               => Is_Done (Now'Old) and then P > P'Old and then I < Items.Count,
        Exceptional_Cases  => (Syntax_Error => Has_Failed (Now'Old))
      is
         A : constant Natural := P;
         K : Natural;
      begin
         I := 1;  --  some paths only fail
         if K_Of (P) /= Keyword then
            if V (P) = Open_Label then
               Scan (P + 1, Only (Close_Label), No_Words, """>>""", Found => K);
               Simple (Label, A, K, I);
               return;
            elsif K_Of (P) not in Identifier | Text and then V (P) /= Target_Name then
               Fail ("unexpected """ & Img (P) & """");
            elsif K_Of (P) = Identifier
                    and then V (P + 1) = Colon
                    and then K_Of (P + 2) = Keyword
                    and then V (P + 2) in K_Loop | K_While | K_For | K_Declare | K_Begin
            then
               P := P + 2;
               Read_Compound (A, Img (A), I);
               Items.Data (I).Label := A;
               return;
            end if;

            --  Object, number, exception and component declarations, or a statement.
            Simple_From (Plain, A, P, I);
            return;
         end if;
         case V (P) is
            when K_If | K_Case | K_Loop | K_While | K_Declare | K_Begin | K_Accept | K_Select =>
               Read_Compound (A, "", I);
            when K_For =>
               Read_For (I);
            when K_Generic =>
               Read_Generic (A, I);
            when K_Package =>
               Read_Package (A, I);
            when K_Overriding | K_Not =>
               P := P + (if V (P) = K_Not then 2 else 1);
               Read_Subprogram (A, I);
            when K_Procedure | K_Function =>
               Read_Subprogram (A, I);
            when K_Task | K_Protected =>
               Read_Concurrent (A, I);
            when K_Entry =>
               Read_Entry (I);
            when K_Separate =>
               Read_Separate (I);
            when K_Type =>
               Read_Type (I);
            when K_Return =>
               Read_Return (I);
            when K_Private =>
               Read_Private (I);
            when K_Use =>
               Simple_From (Use_Clause, A, A + 1, I);
            when K_With | K_Limited =>
               Simple_From (With_Clause, A, A + 1, I);
            when K_Subtype =>
               Simple_From (Subtype_Decl, A, A + 1, I);
            when K_Pragma =>
               Simple_From (Pragma_Item, A, A + 1, I);
            when K_Null =>
               Simple_From (Null_Stmt, A, A, I);
            when K_Exit =>
               Simple_From (Exit_Stmt, A, A, I);
            when K_Goto =>
               Simple_From (Goto_Stmt, A, A, I);
            when K_Raise =>
               Simple_From (Raise_Stmt, A, A, I);
            when K_Delay =>
               Simple_From (Delay_Stmt, A, A, I);
            when K_Requeue =>
               Simple_From (Requeue_Stmt, A, A, I);
            when K_Abort =>
               Simple_From (Abort_Stmt, A, A, I);
            when K_Terminate =>
               Simple_From (Terminate_Stmt, A, A, I);
            when K_End =>
               Fail ("unexpected ""end""");
            when others =>
               Fail ("unexpected """ & Img (P) & """");
         end case;
      end Read_One;

      procedure Read_Item (I : out Positive) is
      begin
         if Depth = Max_Depth then
            Fail ("nested too deeply");
         end if;
         Depth := Depth + 1;
         Read_One (I);
         Depth := Depth - 1;
      end Read_Item;
   begin
      Item_Lists.Clear (Items);
      Part_Lists.Clear (Parts);
      Item_Lists.Append (Items, (others => <>));
      Part_Lists.Append (Parts, (others => <>));
      if Size > 0 then
         Read_Items (No_Words, First);
      else
         First := 0;
      end if;
   end Read_Tree;

   --  Two operands in a row: what is missing between them is a semicolon, or an operator.
   --  Expressions are flat ranges of tokens, so Read_Items does not notice this.
   procedure Find_Neighbours (S : Source; Problems : in out Problem_Lists.List)
   with
     Always_Terminates,
     Pre  => Is_Read (S) and then Problem_Lists.Is_Valid (Problems) and then Problems.Count = 0,
     Post => Problem_Lists.Is_Valid (Problems) and then Problems.Count <= S.List.Count
   is
      D : Integer := 0;
   begin
      for K in 1 .. S.List.Count - 1 loop
         pragma Loop_Invariant (Problem_Lists.Is_Valid (Problems) and then Problems.Count < K and then D in -K .. K);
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
                  or else (X.Word = K_Null and then X.Kind = Keyword and then Word_At (S, K - 2) /= K_Not))
                 and then (Y.Kind in Identifier | Number | Text | Char
                             or else (Y.Kind = Keyword and then Y.Word in K_Null | K_Raise | K_Delay | K_Goto | K_Pragma))
            then
               Report
                 (Problems,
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
   procedure Sort (L : in out Problem_Lists.List)
   with
     Always_Terminates,
     Pre  => Problem_Lists.Is_Valid (L) and then L.Count <= Problem_Lists.Max_Count,
     Post => Problem_Lists.Is_Valid (L) and then L.Count = L.Count'Old
   is
      Left : Problem_Lists.List;  --  not on the stack, since there can be a hundred thousand

      --  A .. B - 1
      procedure Sort (A, B : Natural)
      with
        Always_Terminates,
        Subprogram_Variant => (Decreases => B - A),
        Pre                =>
          Problem_Lists.Is_Valid (L)
            and then Problem_Lists.Is_Valid (Left)
            and then L.Count <= Problem_Lists.Max_Count
            and then A <= B
            and then B <= L.Count,
        Post               =>
          Problem_Lists.Is_Valid (L) and then Problem_Lists.Is_Valid (Left) and then L.Count = L.Count'Old
      is
         M    : constant Natural := (A + B) / 2;
         I, J : Natural;
      begin
         if B - A < 2 then
            return;
         end if;
         Sort (A, M);
         Sort (M, B);
         if L.Data (M - 1).From > L.Data (M).From then
            Problem_Lists.Clear (Left);
            for K in A .. M - 1 loop
               pragma Loop_Invariant (Problem_Lists.Is_Valid (Left) and then Left.Count = K - A);
               Problem_Lists.Append (Left, L.Data (K));
            end loop;
            I := A;
            J := M;
            for K in A .. B - 1 loop
               pragma Loop_Invariant (Problem_Lists.Is_Valid (L) and then L.Count = L.Count'Loop_Entry);
               pragma Loop_Invariant (I in A .. M and then J in M .. B);
               if J >= B or else (I < M and then Left.Data (I - A).From <= L.Data (J).From) then
                  exit when I >= M;
                  L.Data (K) := Left.Data (I - A);
                  I := I + 1;
               else
                  L.Data (K) := L.Data (J);
                  J := J + 1;
               end if;
            end loop;
         end if;
      end Sort;
   begin
      Sort (0, L.Count);
      Problem_Lists.Free (Left);
   end Sort;

   --  Hands the elements of From over to To, which must have no room of its own. From is empty then.
   procedure Move (From, To : in out Problem_Lists.List)
   with
     Always_Terminates,
     Pre  => Problem_Lists.Is_Valid (From) and then To.Data = null,
     Post =>
       Problem_Lists.Is_Valid (To)
         and then To.Count = From.Count'Old
         and then From.Data = null
         and then From.Count = 0
   is
   begin
      To.Data := From.Data;
      To.Count := From.Count;
      From.Data := null;
      From.Count := 0;
   end Move;

   procedure Parse (T : in out Tree; Text : String) is
      Problems : Problem_Lists.List;  --  those of T.Source, which must not change while Read_Tree reads it

      --  An error at token K, unless there is another one: not even one of the lexer
      procedure Report_At (K : Integer; Message : String)
      with
        Always_Terminates,
        Pre  =>
          Is_Read (T.Source)
            and then K in 0 .. T.Source.List.Count - 1
            and then Problem_Lists.Is_Valid (Problems)
            and then Problems.Count = 0,
        Post => Problem_Lists.Is_Valid (Problems) and then Problems.Count = 1
      is
         From : constant Natural := T.Source.List.Data (K).At_Unit;
      begin
         Report (Problems, From, From + T.Source.List.Data (K).Length, Message, By_Parser => True);
      end Report_At;
   begin
      Read (T.Source, Text);
      Move (T.Source.Problems, Problems);
      Read_Tree (T.Source, T.Items, T.Parts, Problems, T.First);

      --  Each of the following checks is only made if no problem is known so far.
      if T.Source.Too_Deep >= 0 and then Problems.Count = 0 then
         Report_At (T.Source.Too_Deep, "nested too deeply");
      end if;
      if Problems.Count = 0 then
         Find_Neighbours (T.Source, Problems);
      end if;
      if T.Source.Unpaired >= 0 and then Problems.Count = 0 then
         Report_At
           (T.Source.Unpaired,
            (case Word_At (T.Source, T.Source.Unpaired) is
               when Open_Paren => "missing "")""",
               when Open_Bracket => "missing ""]""",
               when others => "unexpected """ & Image (T.Source, T.Source.Unpaired) & """"));
      end if;
      Sort (Problems);
      Move (Problems, T.Source.Problems);
   end Parse;

   procedure Free (T : in out Tree) is
   begin
      Tokens.Free (T.Source);
      Item_Lists.Free (T.Items);
      Part_Lists.Free (T.Parts);
      T.First := 0;
   end Free;

end Syntax;
