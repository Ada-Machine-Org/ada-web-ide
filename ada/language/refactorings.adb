--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Fragments;
use Fragments;
with Growing;
with Long_Texts;
with Maps;
with Model;
with Numerals;
with References;
use References;
with Tokens;
use Tokens;
with Unicode_Text;
with Worlds;
use Worlds;

package body Refactorings is

   use type Maps.Key;

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";
   function "&" (Left : Character; Right : String) return String renames Long_Texts."&";

   use Model;
   use Syntax;

   use type Numerals.Number;


   None : constant := Model.None;
   LF   : constant Character := ASCII.LF;

   function Lower (S : String) return Name is (Name_Of (Unicode_Text.Lower (S)));

   procedure Include (L : in out Name_Lists.List; N : Name) is
   begin
      if not Has (L, N) then
         Name_Lists.Append (L, N);
      end if;
   end Include;

   --------------
   --  Rename  --
   --------------

   function Is_Foreign (Unit_Name : String) return String is
      Dot  : constant Natural := Ada.Strings.Fixed.Index (Unit_Name, ".");
      Root : String renames Unit_Name (Unit_Name'First .. (if Dot = 0 then Unit_Name'Last else Dot - 1));
   begin
      if Is_Standard (Lower (Unit_Name)) then
         return Unit_Name & " is predefined in every Ada program.";
      elsif Is_Predefined (Lower (Root)) then
         return "Names starting with " & Root & " belong to the Ada standard library or the compiler.";
      end if;
      for I in 0 .. Library.Count - 1 loop
         if Maps.Get (Library.Data (I).Roots, Maps.Key (Lower (Root))) /= Maps.Absent then
            return "Names starting with " & Root & " belong to crate " & Image (Library.Data (I).Name) & ".";
         end if;
      end loop;
      return "";
   end Is_Foreign;

   --  Is a token one for which the analysis chose among several?
   function Is_Doubtful (A : Analysis; U : Unit_Access; K : Natural) return Boolean is
     (for some T in 0 .. A.Worlds.Count - 1 =>
        Maps.Get (A.Worlds.Data (T).Doubts, Maps.Pair (U.Slot, K)) /= Maps.Absent);

   --  What owns the scope in which R is declared, or Nothing
   function Owner_Of_Scope (R : Ref) return Ref is
     (if Sym (R).Scope = None or else R.U.D.Scopes.Data (Sym (R).Scope).Owner = None
      then Nothing
      else (R.U, R.U.D.Scopes.Data (Sym (R).Scope).Owner));

   --  What token K, a name in document Doc, can mean in world T, see Worlds.Find_Meanings
   procedure Find_Meanings
     (A : Analysis; T, Doc, K : Natural; List : in out Ref_Lists.List; Is_All : out Boolean)
   is
      U : constant Unit_Access := A.Docs.Data (Doc).U;
   begin
      Find_Meanings
        (A.Worlds.Data (T).W.all,
         U,
         K,
         (if V (U, K - 1) = Dot and then K >= 2 then Meaning (A.Worlds.Data (T).all, Doc, K - 2) else Nothing),
         List,
         Is_All);
   end Find_Meanings;

   --  Lets G grow by the subprograms and literals of the same name that some place can mean instead of one of G if
   --  arguments and types are left aside, and by those that go with them in the same way. Those of crates and library
   --  units stay out, because their names are fixed or belong to files. Count is how many were added.
   procedure Add_Overloads (A : Analysis; G : in out Group; Count : out Natural) is
      Old     : constant Natural := G.Count;
      N       : constant Name := Sym (G.Data (0)).Lower;
      List    : Ref_Lists.List;  --  what the places can mean, one segment for each kind of place
      Sets    : Segment_Lists.List;
      Members : Maps.Map;  --  of G

      procedure Find_Sets (T, D : Natural) is
         U        : constant Unit_Access := A.Docs.Data (D).U;
         Seen     : Maps.Map;  --  scopes, and what the name was selected from
         R, From  : Ref;
         Key      : Maps.Key;
         First    : Natural;
         Is_All   : Boolean;
      begin
         for K in 0 .. Size (U) - 1 loop
            if Value (U, K) = N and then Kind (U, K) = Identifier then
               R := Meaning (A.Worlds.Data (T).all, D, K);
               From := (if V (U, K - 1) = Dot and then K >= 2 then Meaning (A.Worlds.Data (T).all, D, K - 2) else Nothing);
               if R /= Nothing
                    and then Sym (R).Kind in Subprogram_Symbol | Literal
                    and then (V (U, K - 1) /= Dot or else Is_Symbol (From))
               then
                  Key := (if Is_Symbol (From) then Key_Of (From) else Key_Of ((U, U.D.Scope_At.Data (K))));
                  Key := Key * 2 + Maps.Key (Boolean'Pos (Is_Symbol (From)));
                  if Maps.Get (Seen, Key) = Maps.Absent then
                     Maps.Set (Seen, Key, 1);
                     First := List.Count;
                     Find_Meanings (A, T, D, K, List, Is_All);
                     Segment_Lists.Append (Sets, (First, List.Count));
                  end if;
               end if;
            end if;
         end loop;
         Maps.Clear (Seen);
      end Find_Sets;

      Is_Done : Boolean;
      R       : Ref;
   begin
      Count := 0;
      if Sym (G.Data (0)).Kind not in Subprogram_Symbol | Literal or else Sym (G.Data (0)).Scope = None then
         return;
      end if;
      for T in 0 .. A.Worlds.Count - 1 loop
         for D in 0 .. A.Docs.Count - 1 loop
            if Sees (A.Worlds.Data (T).all, D) then
               Find_Sets (T, D);
            end if;
         end loop;
      end loop;
      for I in 0 .. G.Count - 1 loop
         Maps.Set (Members, Key_Of (G.Data (I)), 1);
      end loop;
      loop
         Is_Done := True;
         for S in 0 .. Sets.Count - 1 loop
            if (for some I in Sets.Data (S).First .. Sets.Data (S).Last - 1 =>
                  Maps.Get (Members, Key_Of (List.Data (I))) /= Maps.Absent)
            then
               for I in Sets.Data (S).First .. Sets.Data (S).Last - 1 loop
                  R := List.Data (I);
                  if Maps.Get (Members, Key_Of (R)) = Maps.Absent
                       and then Doc_Of (A, R.U) >= 0
                       and then Sym (R).Scope /= None
                       and then not Is_Main (R)
                  then
                     Maps.Set (Members, Key_Of (R), 1);
                     Ref_Lists.Append (G, R);
                     Is_Done := False;
                  end if;
               end loop;
               Sets.Data (S).Last := Sets.Data (S).First;
            end if;
         end loop;
         exit when Is_Done;
      end loop;
      Count := G.Count - Old;
      Maps.Clear (Members);
      Segment_Lists.Free (Sets);
      Ref_Lists.Free (List);
   end Add_Overloads;

   --  Is there a place that may mean one of G, but where the analysis cannot tell? Then the reason not to rename, else
   --  "". R is the first of G. List: all places where it is certain.
   --  With_Overloads: a place is clear enough if all that it can mean is in G.
   function Unclear (A : Analysis; G : Group; List : Occurrence_Lists.List; With_Overloads : Boolean) return String is
      R : constant Ref := G.Data (0);

      function Is_Overloaded (Doc, K : Natural) return String is
        (Image (A.Docs.Data (Doc).U, K)
         & " is overloaded, and it is not clear which one "
         & Place_Of (A, Doc, From_Unit (A.Docs.Data (Doc).U, K))
         & " means.");

      Home     : constant Name := R.U.Name;
      Owner    : constant Ref := Owner_Of_Scope (R);
      Is_Local : constant Boolean :=
        Owner /= Nothing
          and then Sym (Owner).Kind in Subprogram_Symbol | Task_Symbol
          and then Sym (R).Kind /= Parameter;

      function Is_Explained (Doc, K : Natural) return Boolean is
        (for some T in 0 .. A.Worlds.Count - 1 =>
           Sees (A.Worlds.Data (T).all, Doc)
             and then (Meaning (A.Worlds.Data (T).all, Doc, K) /= Nothing
                         or else A.Worlds.Data (T).Meant.Data (Doc).Known.Data (K) = 1));

      --  Is M, or a parameter of it if it is about one, to be renamed?
      function Is_Concerned (M : Ref) return Boolean is
        (if Sym (R).Kind = Parameter
         then (for some I in 0 .. Sym (M).Parameters - 1 => Has (G, Parameter_Of (M, I)))
         else Has (G, M));

      --  A doubtful token: does it stop the renaming?
      function Is_In_The_Way (Doc, K : Natural) return Boolean is
         Can_Mean                 : Ref_Lists.List;
         Is_All, Has_One, Has_Other : Boolean := False;
      begin
         for T in 0 .. A.Worlds.Count - 1 loop
            if Sees (A.Worlds.Data (T).all, Doc) then
               Ref_Lists.Clear (Can_Mean);
               Find_Meanings (A, T, Doc, K, Can_Mean, Is_All);
               Has_One := Can_Mean.Count = 0 and then not Is_All;
               Has_Other := not Is_All;
               for I in 0 .. Can_Mean.Count - 1 loop
                  if Is_Concerned (Can_Mean.Data (I)) then
                     Has_One := True;
                  else
                     Has_Other := True;
                  end if;
               end loop;
               exit when Has_One and then (Has_Other or else not With_Overloads);
               Has_One := False;
            end if;
         end loop;
         Ref_Lists.Free (Can_Mean);
         return Has_One;
      end Is_In_The_Way;

      --  The name of what is called with `K => ...`, or None
      function Callee_Of (U : Unit_Access; K : Integer) return Integer is
         Depth : Natural := 0;
      begin
         if V (U, K + 1) = Arrow then
            for I in reverse 1 .. K - 1 loop
               case V (U, I) is
                  when Close_Paren => Depth := Depth + 1;
                  when Open_Paren  =>
                     if Depth = 0 then
                        return I - 1;
                     end if;
                     Depth := Depth - 1;
                  when Semicolon   => exit when Depth = 0;
                  when others      => null;
               end case;
            end loop;
         end if;
         return None;
      end Callee_Of;

      --  Does the text know the package in which R is declared?
      function Is_Near (Doc : Natural) return Boolean is
         U : constant Unit_Access := A.Docs.Data (Doc).U;
      begin
         if U.Name = Home then
            return True;
         end if;
         for T in 0 .. A.Worlds.Count - 1 loop
            if Sees (A.Worlds.Data (T).all, Doc) then
               declare
                  W : World renames A.Worlds.Data (T).W.all;
                  S : constant Segment := Withed (W, U);
               begin
                  if (for some I in S.First .. S.Last - 1 =>
                        W.Withed_Names.Data (I) = Home or else Is_Below (W.Withed_Names.Data (I), Home))
                  then
                     return True;
                  end if;
               end;
            end if;
         end loop;
         return False;
      end Is_Near;

      U : Unit_Access;
      C : Integer;
   begin
      if Sym (R).Kind = Parameter then
         for D in 0 .. A.Docs.Count - 1 loop
            U := A.Docs.Data (D).U;
            for K in 0 .. Size (U) - 1 loop
               if Value (U, K) = Sym (R).Lower then
                  C := Callee_Of (U, K);
                  if C /= None and then Is_Doubtful (A, U, C) and then Is_In_The_Way (D, C) then
                     return Is_Overloaded (D, C);
                  end if;
               end if;
            end loop;
         end loop;
      elsif Sym (R).Kind in Subprogram_Symbol | Literal then
         for I in 0 .. List.Count - 1 loop
            if not With_Overloads and then Is_Doubtful (A, A.Docs.Data (List.Data (I).Doc).U, List.Data (I).Tok) then
               return Is_Overloaded (List.Data (I).Doc, List.Data (I).Tok);
            end if;
         end loop;
         for D in 0 .. A.Docs.Count - 1 loop
            U := A.Docs.Data (D).U;
            for K in 0 .. Size (U) - 1 loop
               if Value (U, K) = Sym (R).Lower and then Is_Doubtful (A, U, K) and then Is_In_The_Way (D, K) then
                  return Is_Overloaded (D, K);
               end if;
            end loop;
         end loop;
      end if;
      for D in 0 .. A.Docs.Count - 1 loop
         U := A.Docs.Data (D).U;
         if not Is_Local or else U = R.U then
            for K in 0 .. Size (U) - 1 loop
               if Value (U, K) = Sym (R).Lower
                    and then Kind (U, K) = Identifier
                    and then V (U, K - 1) /= Tick
                    and then not Is_Explained (D, K)
               then
                  exit when not Is_Near (D);
                  return
                    """"
                    & Fragments.Image (R)
                    & """ also occurs in "
                    & Place_Of (A, D, From_Unit (U, K))
                    & ", where its meaning is not clear.";
               end if;
            end loop;
         end if;
      end loop;
      return "";
   end Unclear;

   --  Renames the documents of a package and its children.
   procedure Rename_Documents (P : in out Plan; From, To : Name) is
      N : constant String := Image (From);
      I : Name;
   begin
      for D in 0 .. P.Base.Docs.Count - 1 loop
         I := P.Base.Docs.Data (D).Unit_Name;
         if I = From or else Is_Below (I, From) then
            I := Name_Of (Image (To) & Image (I) (N'Length + 1 .. Image (I)'Last));
            P.Renamed.Data (D) := Id_Of (I, P.Base.Docs.Data (D).Side, P.Base.Docs.Data (D).Board);
            if Find (P.Before.all, P.Renamed.Data (D)) >= 0 then
               Refuse (P, "A package named " & Title (To) & " already exists.");
               return;
            end if;
         end if;
      end loop;
   end Rename_Documents;

   procedure Rename
     (P              : in out Plan;
      Doc, Position  : Natural;
      New_Name       : String;
      In_Comments    : Boolean;
      With_Overloads : Boolean := False)
   is
      A       : Analysis renames P.Before.all;
      G       : Group;
      List    : Occurrence_Lists.List;
      R       : Ref;
      Is_Unit : Boolean;

      --  Counts the name in comment C of U, and replaces it there if that is wanted.
      procedure Look_Into (D : Natural; U : Unit_Access; C : Comment; Old : String) is
         Text  : constant String := Fragments.Text (U, C.From, C.To);
         Place : Natural := Ada.Strings.Fixed.Index (Text, Old);
      begin
         while Place > 0 loop
            if Is_Word (Text, Place, Place + Old'Length - 1) then
               P.In_Comments := P.In_Comments + 1;
               if In_Comments then
                  Add
                    (P,
                     D,
                     C.From + Place - Text'First,
                     C.From + Place - Text'First + Old'Length,
                     New_Name);
               end if;
               Place := Place + Old'Length - 1;
            end if;
            exit when Place >= Text'Last;
            Place := Ada.Strings.Fixed.Index (Text, Old, Place + 1);
         end loop;
      end Look_Into;

      procedure Work is
         Old : constant String := Fragments.Image (R);
         Why : constant String := Unclear (A, G, List, With_Overloads);
         D   : Integer := -1;
         U   : Unit_Access;
      begin
         if Why /= "" then
            Refuse (P, Why);
            return;
         end if;
         P.Title := To_Unbounded_String ("Rename " & Old & " to " & New_Name);
         P.New_Name := To_Unbounded_String (New_Name);
         P.Count := List.Count;
         P.Packages := 0;
         P.In_Comments := 0;
         for I in 0 .. List.Count - 1 loop
            U := A.Docs.Data (List.Data (I).Doc).U;
            Add (P, List.Data (I).Doc, Tok (U, List.Data (I).Tok).From, Tok (U, List.Data (I).Tok).To, New_Name);
            if List.Data (I).Doc /= D then
               D := List.Data (I).Doc;
               if (for all J in 0 .. I - 1 =>
                     A.Docs.Data (List.Data (J).Doc).Unit_Name /= A.Docs.Data (D).Unit_Name)
               then
                  P.Packages := P.Packages + 1;
               end if;
               for C in 0 .. U.Tree.Source.Comments.Count - 1 loop
                  Look_Into (D, U, Comment_At (U, C), Old);
               end loop;
            end if;
         end loop;
         if Is_Unit and then R.U.Name /= Nameless then
            declare
               Above : constant Name := Parent (R.U.Name);
               To    : constant Name :=
                 (if Above = Nameless then Lower (New_Name) else Child (Above, Lower (New_Name)));
               Taken : constant String := Is_Foreign (Image (To));
            begin
               if To /= R.U.Name and then Taken /= "" then
                  Refuse (P, Taken);
               elsif To /= R.U.Name then
                  Rename_Documents (P, R.U.Name, To);
               end if;
            end;
         end if;
         P.Focus := (if P.Renamed.Data (Doc) = Nameless then P.Base.Docs.Data (Doc).Id else P.Renamed.Data (Doc));
      end Work;
   begin
      Read_Symbols_At (A, Doc, Position, G);
      if G.Count = 0 then
         Refuse (P, "There is no name here to rename.");
         return;
      end if;
      R := G.Data (0);
      Is_Unit := Is_Main (R) and then Sym (R).Scope = None;
      for I in 0 .. G.Count - 1 loop
         if Doc_Of (A, G.Data (I).U) < 0 then
            Refuse
              (P,
               """"
               & Fragments.Image (R)
               & """ is declared in crate "
               & Image (Crate_Of (G.Data (I).U).Name)
               & ", which is read-only.");
            exit;
         end if;
      end loop;
      if Is_Refused (P) then
         null;
      elsif not Is_Identifier (New_Name) then
         Refuse
           (P,
            """"
            & New_Name
            & (if Is_Keyword (New_Name) then """ is a reserved word." else """ is not an Ada identifier."));
      elsif New_Name = Fragments.Image (R) then
         Refuse (P, "Type a new name.");
      elsif Is_Unit and then P.Base.Docs.Data (Doc_Of (A, R.U)).Board /= Nameless then
         Refuse (P, "Board is the fixed name of the package that holds each target's wiring.");
      elsif Is_Unit and then Sym (R).Kind = Subprogram_Symbol and then not Is_Main_Name (P.Base, Lower (New_Name)) then
         Refuse
           (P,
            "The project's procedure is called "
            & Main_Names (P.Base)
            & ". Put other subprograms into packages.");
      elsif Is_Unit and then not Is_ASCII (New_Name) then
         Refuse (P, """" & New_Name & """ cannot be the name of a package: files are named after it.");
      else
         declare
            Alone : constant Natural := G.Count;
         begin
            Add_Overloads (A, G, P.Overloads);
            G.Count := (if With_Overloads then G.Count else Alone);
         end;
         Find_All (A, G, List);
         Work;
      end if;
      Ref_Lists.Free (G);
      Occurrence_Lists.Free (List);
      Verify (P, Same_Tokens => True);
   end Rename;

   --------------------------
   --  Finding statements  --
   --------------------------

   --  The tokens that From .. To touches. First is -1 if there are none.
   function Selection (U : Unit_Access; From, To : Natural) return Token_Range is
      R : Token_Range;
   begin
      if From = To then
         R.First := Token_At (U.Tree.Source, From);
         return (if R.First < 0 then No_Range else (R.First, R.First + 1));
      end if;
      for K in 0 .. Size (U) - 1 loop
         if To_Unit (U, K) > From and then R.First < 0 then
            R.First := K;
         end if;
         if From_Unit (U, K) < To then
            R.Last := K + 1;
         end if;
      end loop;
      return (if R.First < 0 or else R.Last <= R.First then No_Range else R);
   end Selection;

   --  Whole statements that follow each other: items First to Last, tokens A .. B - 1
   type Run is record
      First, Last, A, B : Integer := 0;
   end record;

   --  The first list of an item with this role, or 0
   function List_Of (U : Unit_Access; I : Item; Role : Roles) return Natural is
      P : Natural := I.Parts;
   begin
      while P /= 0 loop
         if U.Tree.Parts.Data (P).Is_List and then U.Tree.Parts.Data (P).Role = Role then
            return U.Tree.Parts.Data (P).First;
         end if;
         P := U.Tree.Parts.Data (P).Next;
      end loop;
      return 0;
   end List_Of;

   --  The smallest run that covers tokens A .. B - 1, in the list that begins with item First or deeper inside. Its
   --  First is 0 if there is none.
   function Run_Of (U : Unit_Access; First : Natural; A, B : Natural) return Run is
      R    : Run;
      I, P : Natural := First;
   begin
      while I /= 0 loop
         if U.Tree.Items.Data (I).B > A and then R.First = 0 then
            R.First := I;
         end if;
         if U.Tree.Items.Data (I).A < B and then R.First /= 0 then
            R.Last := I;
         end if;
         I := U.Tree.Items.Data (I).Next;
      end loop;
      if R.First = 0 or else R.Last = 0 then
         return (others => 0);
      end if;
      R.A := U.Tree.Items.Data (R.First).A;
      R.B := U.Tree.Items.Data (R.Last).B;
      if R.First = R.Last then
         P := U.Tree.Items.Data (R.First).Parts;
         while P /= 0 loop
            if U.Tree.Parts.Data (P).Is_List and then U.Tree.Parts.Data (P).Role /= Declarations then
               I := U.Tree.Parts.Data (P).First;
               if I /= 0 and then U.Tree.Items.Data (I).A <= A then
                  while U.Tree.Items.Data (I).Next /= 0 loop
                     I := U.Tree.Items.Data (I).Next;
                  end loop;
                  if U.Tree.Items.Data (I).B >= B then
                     declare
                        Inner : constant Run := Run_Of (U, U.Tree.Parts.Data (P).First, A, B);
                     begin
                        if Inner.First /= 0 then
                           return Inner;
                        end if;
                     end;
                  end if;
               end if;
            end if;
            P := U.Tree.Parts.Data (P).Next;
         end loop;
      end if;
      return R;
   end Run_Of;

   --  Would a new declaration of N inside the body of S hide or repeat something? Then the reason, else "".
   function Is_Taken (A : Analysis; Doc : Natural; S : Ref; New_Name : String) return String is
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      N : constant Name := Lower (New_Name);
      I : constant Item := Item_Of (S);
      R : Ref;
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         if Sees (A.Worlds.Data (T).all, Doc) then
            R :=
              Look_Up
                (A.Worlds.Data (T).W.all,
                 N,
                 (if Sym (S).Inside = None then U.D.Root else Sym (S).Inside),
                 U,
                 U)
                .First;
            if R = Opaque_Guessed and then (for some K in I.A .. I.B - 1 => Value (U, K) = N) then
               return """" & New_Name & """ is already used in " & Fragments.Image (S) & ".";
            elsif R /= Nothing and then R /= Opaque_Standard and then R /= Opaque_Guessed then
               return
                 """"
                 & New_Name
                 & """ already means something else in "
                 & Place_Of (A, Doc, From_Unit (U, I.Begin_At))
                 & ".";
            end if;
            for X in 0 .. U.D.Symbols.Count - 1 loop
               if U.D.Symbols.Data (X).Lower = N and then U.D.Symbols.Data (X).Tok in I.A .. I.B - 1 then
                  return """" & New_Name & """ is already declared in " & Fragments.Image (S) & ".";
               end if;
            end loop;
         end if;
      end loop;
      return "";
   end Is_Taken;

   --  Puts Text ahead of the word begin of S, among its declarations. Text has no line end of its own. Is_Apart: with
   --  empty lines around it
   procedure Insert_Inside (P : in out Plan; Doc : Natural; S : Ref; Text : String; Is_Apart : Boolean) is
      Place    : Natural;
      Is_Alone : Boolean;
      Gap      : constant String := (if Is_Apart then [1 => LF] else "");
   begin
      Line_Of (S.U, Item_Of (S).Begin_At, Place, Is_Alone);
      Add (P, Doc, Place, Place, (if Is_Alone then "" else [1 => LF]) & Gap & Text & LF & Gap);
   end Insert_Inside;

   -------------------------
   --  Extract procedure  --
   -------------------------

   function Name_Of_Type (T : Ref; U : Unit_Access) return String is
     (if T.U = U
      then Fragments.Image (T)
      elsif Sym (T).Scope = Members_Of (Main (T.U))
              and then not Sym (T).Is_Private
              and then not Sym (Main (T.U)).Is_Generic
      then Full_Name (T.U) & "." & Fragments.Image (T)
      else "");

   --  The type of a loop parameter without a subtype mark, from the bounds; "" if they do not tell
   function Loop_Type (T : World_Of_Target; Doc : Natural; S : Ref) return String is
      U        : constant Unit_Access := S.U;
      First    : constant Natural := Sym (S).Tok + (if V (U, Sym (S).Tok + 2) = K_Reverse then 3 else 2);
      Last     : Natural := First;  --  the word loop
      Is_Plain : Boolean := True;
      R, Of_It : Ref;
   begin
      if Sym (S).Is_Handler or else V (U, Sym (S).Tok + 1) /= K_In then
         return "";
      end if;
      while V (U, Last) /= K_Loop loop
         if V (U, Last) = Tick or else Last >= Size (U) then
            return "";
         end if;
         Last := Last + 1;
      end loop;
      for K in First .. Last - 1 loop
         R := Meaning (T, Doc, K);
         if Is_Kind (R, Type_Symbol) then
            return Text_Of (U, First, K + 1);
         elsif Kind (U, K) = Identifier and then V (U, K + 1) /= Dot then
            if R = Nothing or else not Is_Set (Sym (R).Subtype_Mark) then
               Is_Plain := Is_Plain and then Is_Kind (R, Object) and then Sym (R).Is_Constant;
            else
               Of_It := Type_Of (T.W.all, R);
               if Is_Symbol (Of_It) then
                  return Name_Of_Type (Of_It, U);
               end if;
               declare
                  Mark : constant String := Mark_Text (R.U, Sym (R).Subtype_Mark);
               begin
                  if Unicode_Text.Lower (Mark) not in "integer" | "natural" | "positive" then
                     return (if Is_Standard (Lower (Mark)) then Mark else "");
                  end if;
               end;
            end if;
         end if;
      end loop;
      return (if Is_Plain then "Integer" else "");
   end Loop_Type;

   procedure Extract_Procedure (P : in out Plan; Doc, From, To : Natural; New_Name : String) is
      A         : Analysis renames P.Before.all;
      U         : constant Unit_Access := A.Docs.Data (Doc).U;
      T         : constant Target_Access := World_With (A, Doc);
      Selected  : constant Token_Range := Selection (U, From, To);
      S         : Ref;
      I         : Item;  --  of S
      R         : Run;
      Is_Inside : Boolean;  --  the procedure goes into S
      Has_Calls : Boolean := False;  --  of subprograms of S

      type Variable is record
         Sym      : Ref;
         Is_Read  : Boolean := False;
         Is_Write : Boolean := False;
         Is_Out   : Boolean := False;  --  written as a whole before anything else happens to it
      end record;
      package Variable_Lists is new Growing (Variable);
      Variables : Variable_Lists.List;

      function Index_Of (R : Ref) return Integer is
      begin
         for I in 0 .. Variables.Count - 1 loop
            if Variables.Data (I).Sym = R then
               return I;
            end if;
         end loop;
         return -1;
      end Index_Of;

      --  Does the selection leave more than itself?
      function Way_Out return String is
         Loops : Integer := 0;

         function Has_Label (N : Name) return Boolean is
           (for some K in R.A .. R.B - 1 => Value (U, K) = N and then V (U, K + 1) = Colon);
      begin
         for K in R.A .. R.B - 1 loop
            if Kind (U, K) = Keyword then
               case V (U, K) is
                  when K_Loop =>
                     Loops := Loops + (if V (U, K - 1) = K_End then -1 else 1);
                  when K_Return =>
                     return "The selection contains ""return"", which would then only leave " & New_Name & ".";
                  when K_Exit =>
                     if Kind (U, K + 1) = Identifier and then not Has_Label (Value (U, K + 1)) then
                        return
                          "The selection contains an ""exit"" from loop " & Units.Image (U, K + 1) & " outside it.";
                     elsif Loops = 0 then
                        return "The selection contains an ""exit"" from a loop outside it.";
                     end if;
                  when K_Goto | K_Accept | K_Requeue =>
                     return "Statements with """ & Image (Value (U, K)) & """ cannot be extracted.";
                  when others =>
                     null;
               end case;
            end if;
         end loop;
         return "";
      end Way_Out;

      --  X := X + 1 reads X first.
      function Is_Read_In_Statement (K : Natural) return Boolean is
         E : Natural := K;
      begin
         while V (U, E) /= Semicolon and then E < Size (U) loop
            E := E + 1;
         end loop;
         return (for some J in K + 1 .. E - 1 => Meaning (T.all, Doc, J) = Meaning (T.all, Doc, K));
      end Is_Read_In_Statement;

      --  Is K in one of the selected statements itself, an assignment or a call, and not in one inside of them?
      function Is_On_Top (K : Natural) return Boolean is
         X : Natural := R.First;
      begin
         loop
            if U.Tree.Items.Data (X).Kind = Plain and then K in U.Tree.Items.Data (X).A .. U.Tree.Items.Data (X).B - 1
            then
               return True;
            end if;
            exit when X = R.Last;
            X := U.Tree.Items.Data (X).Next;
         end loop;
         return False;
      end Is_On_Top;

      procedure Note_Use (K : Natural; X : Ref) is
         At_It    : Integer := Index_Of (X);
         Is_Write : constant Boolean := References.Is_Write (A, Doc, K);
         Passed   : constant Ref := Actual_Of (A, Doc, K, K).Parameter;
      begin
         if At_It < 0 then
            At_It := Variables.Count;
            Variable_Lists.Append
              (Variables,
               (Sym    => X,
                Is_Out =>
                  Is_Write
                    and then V (U, K + 1) not in Dot | Open_Paren
                    and then Is_On_Top (K)
                    and then (Passed = Nothing or else Mode_Of (Passed) /= "in out")
                    and then not Is_Read_In_Statement (K),
                others => <>));
         end if;
         Variables.Data (At_It).Is_Write := Variables.Data (At_It).Is_Write or else Is_Write;
         Variables.Data (At_It).Is_Read := Variables.Data (At_It).Is_Read or else not Is_Write;
      end Note_Use;

      procedure Find_Variables is
         X : Ref;
         E : Natural;
      begin
         for K in R.A .. R.B - 1 loop
            X := Meaning (T.all, Doc, K);
            if X /= Nothing
                 and then X.U = U
                 and then X /= S
                 and then Sym (X).Tok not in R.A .. R.B - 1
                 and then Sym (X).Tok in I.A .. I.B - 1
                 and then Sym (X).Kind not in Label_Symbol | Component
                 and then not (Sym (X).Kind = Parameter and then Sym (X).Owner /= S.S and then V (U, K + 1) = Arrow)
            then
               if Sym (X).Kind not in Object | Parameter then
                  Is_Inside := True;
                  Has_Calls := Has_Calls or else Sym (X).Kind = Subprogram_Symbol;
               elsif V (U, K - 1) /= Dot then
                  Note_Use (K, X);
               end if;
            end if;
         end loop;
         --  `for Item of Data`: writing Item writes Data.
         for K in R.A .. R.B - 1 loop
            X := Meaning (T.all, Doc, K);
            if X /= Nothing and then Sym (X).Is_Loop and then X.U = U and then References.Is_Write (A, Doc, K) then
               E := Sym (X).Tok;
               while V (U, E) not in K_Loop | K_Of and then E < Size (U) loop
                  E := E + 1;
               end loop;
               X := (if V (U, E) = K_Of then Meaning (T.all, Doc, E + 1) else Nothing);
               if X /= Nothing and then Index_Of (X) >= 0 then
                  Variables.Data (Index_Of (X)).Is_Write := True;
                  Variables.Data (Index_Of (X)).Is_Out := False;
               end if;
            end if;
         end loop;
      end Find_Variables;

      Formals, Actuals : Unbounded_String;

      procedure Make_Parameters is
      begin
         for J in 0 .. Variables.Count - 1 loop
            declare
               X       : Variable renames Variables.Data (J);
               D       : Symbol renames Sym (X.Sym).all;
               N       : constant String := Fragments.Image (X.Sym);
               Is_Typed : constant Boolean := Is_Set (D.Subtype_Mark);
               Of_Type : constant String :=
                 (if Is_Typed
                  then Mark_Text (U, D.Subtype_Mark)
                  elsif D.Is_Loop
                  then Loop_Type (T.all, Doc, X.Sym)
                  else "");
            begin
               if Has_Calls and then D.Tok < I.Begin_At then
                  null;  --  a nested subprogram may change it behind the back of a copied parameter
               elsif Of_Type = "" and then D.Is_Constant and then Is_Set (D.Init) then
                  Is_Inside := True;  --  a named number: can only be reached there
               elsif Of_Type = "" then
                  Refuse (P, "The type of """ & N & """ is not known here, so it cannot become a parameter.");
                  return;
               elsif Is_Typed and then Kind (U, D.Subtype_Mark.First) = Keyword then
                  Refuse (P, """" & N & """ has an anonymous type and cannot become a parameter.");
                  return;
               else
                  Append
                    (Formals,
                     (if Length (Formals) = 0 then " (" else "; ")
                     & N
                     & " : "
                     & (if not X.Is_Write then "" elsif X.Is_Out then "out " else "in out ")
                     & Of_Type);
                  Append (Actuals, (if Length (Actuals) = 0 then " (" else ", ") & N);
               end if;
            end;
         end loop;
         if Length (Formals) > 0 then
            Append (Formals, ")");
            Append (Actuals, ")");
         end if;
      end Make_Parameters;

      procedure Work is
         Lead  : Tokens.Slice renames Tok (U, R.A).Lead;
         Trail : Tokens.Slice renames Tok (U, R.B - 1).Trail;
         Head  : constant String := "procedure " & New_Name & To_String (Formals);
         Text  : constant String :=
           Head
           & " is"
           & LF
           & "begin"
           & LF
           & (if Is_Empty (Lead)
              then ""
              else Fragments.Text (U, Comment_At (U, Lead.First).From, Comment_At (U, Lead.Last - 1).To) & LF)
           & Text_Of (U, R.A, R.B)
           & (if Is_Empty (Trail)
              then ""
              else "  " & Fragments.Text (U, Comment_At (U, Trail.First).From, Comment_At (U, Trail.Last - 1).To))
           & LF
           & "end "
           & New_Name
           & ";";
         Place : constant Natural := Start_Of (U, I);
      begin
         if Is_Inside then
            Insert_Inside (P, Doc, S, Text, Is_Apart => True);
         else
            Add (P, Doc, Place, Place, Text & LF & LF);
         end if;
         Add (P, Doc, Lead_From (U, R.A), Trail_To (U, R.B - 1), New_Name & To_String (Actuals) & ";");
         P.Title := To_Unbounded_String ("Extract procedure " & New_Name);
         P.Summary := To_Unbounded_String (Head);
         P.Where := To_Unbounded_String ((if Is_Inside then "inside " else "before ") & Fragments.Image (S));
         P.Focus := P.Base.Docs.Data (Doc).Id;
         P.Find := To_Unbounded_String (New_Name);
      end Work;

      procedure Check (Reason : String) is
      begin
         if Reason /= "" and then not Is_Refused (P) then
            Refuse (P, Reason);
         end if;
      end Check;
   begin
      if U.Tree.Source.Problems.Count > 0 then
         Refuse (P, "Fix the syntax errors first.");
         return;
      elsif Selected.First < 0 then
         Refuse (P, "Select one or more statements.");
         return;
      end if;
      S := Enclosing (U, Selected.First);
      if S = Nothing or else Selected.Last > Item_Of (S).End_At then
         Refuse (P, "Select statements inside one subprogram.");
         return;
      end if;
      I := Item_Of (S);
      R := Run_Of (U, List_Of (U, I, Statements), Selected.First, Selected.Last);
      if R.First = 0 then
         Refuse (P, "Select one or more statements.");
         return;
      elsif not Is_Identifier (New_Name) then
         Refuse (P, """" & New_Name & """ is not an Ada identifier.");
         return;
      end if;
      Check (Is_Taken (A, Doc, S, New_Name));
      Check (Way_Out);
      if Is_Refused (P) then
         return;
      end if;
      Is_Inside :=
        Sym (S).Scope = None
          or else not Sym (Main (U)).Has_Members
          or else Is_Kind (Owner_Of_Scope (S), Protected_Symbol);
      Find_Variables;
      Make_Parameters;
      Variable_Lists.Free (Variables);
      if not Is_Refused (P) then
         Work;
      end if;
      Verify (P);
   end Extract_Procedure;

   ------------------------
   --  Extract constant  --
   ------------------------

   function Constant_At (U : Unit_Access; From, To : Natural) return Token_Range is
      R : constant Token_Range := Selection (U, From, To);
   begin
      return
        (if Is_Set (R) and then R.Last - R.First = 1 and then Kind (U, R.First) not in Number | Text | Char
         then No_Range
         else R);
   end Constant_At;

   procedure Extract_Constant (P : in out Plan; Doc, From, To : Natural; New_Name : String; Is_All : Boolean) is
      A         : Analysis renames P.Before.all;
      U         : constant Unit_Access := A.Docs.Data (Doc).U;
      T         : constant Target_Access := World_With (A, Doc);
      R         : constant Token_Range := Constant_At (U, From, To);
      Is_Single : constant Boolean := R.Last - R.First = 1;
      S         : constant Ref := (if Is_Set (R) then Enclosing (U, R.First) else Nothing);
      I         : constant Item := (if S = Nothing then (others => <>) else Item_Of (S));
      Of_Type   : Unbounded_String;

      --  "" if the type cannot be told, or not be named here
      function Type_Of_Expression return String is
         Passed : constant Actual := Actual_Of (A, Doc, R.First, R.Last - 1);
         X      : Ref;
      begin
         if Passed.Parameter /= Nothing then
            X := Type_Of (Passed.World.W.all, Passed.Parameter);
            return
              (if Is_Symbol (X) and then X.U = U
               then Fragments.Image (X)
               elsif Is_Symbol (X)
               then
                 (if First_Of (X.U, Members_Of (Main (X.U)), Sym (X).Lower) = None
                  then ""
                  else Full_Name (X.U) & "." & Fragments.Image (X))
               elsif Is_Set (Sym (Passed.Parameter).Subtype_Mark)
               then Mark_Text (Passed.Parameter.U, Sym (Passed.Parameter).Subtype_Mark)
               else "");
         elsif V (U, R.First - 1) = Assign and then V (U, R.Last) = Semicolon then
            X := Meaning (T.all, Doc, R.First - 2);
            if X /= Nothing and then X.U = U and then Is_Set (Sym (X).Subtype_Mark) then
               return Mark_Text (U, Sym (X).Subtype_Mark);
            end if;
         end if;
         return "";
      end Type_Of_Expression;

      --  Why token K keeps the expression from being constant, or ""
      function Doubt (K : Natural) return String is
         X : constant Ref := Meaning (T.all, Doc, K);
      begin
         if X = Nothing then
            return
              (if Kind (U, K) = Identifier
                 and then V (U, K - 1) /= Tick
                 and then V (U, K + 1) /= Arrow
                 and then not Is_Standard (Value (U, K))
                 and then not (Is_Predefined (Value (U, K)) and then V (U, K + 1) = Dot)
               then "It is not known here whether """ & Units.Image (U, K) & """ always has the same value."
               else "");
         end if;
         declare
            N : constant String := """" & Fragments.Image (X) & """";
         begin
            if X.U = U and then Sym (X).Tok in I.Begin_At .. I.B - 1 then
               return N & " exists only inside the statements, so this cannot be a constant.";
            elsif (Sym (X).Kind = Object and then (not Sym (X).Is_Constant or else Sym (X).Is_Loop))
                    or else (Sym (X).Kind = Parameter and then Mode_Of (X) /= "in")
            then
               return N & " is a variable, so its value here is not constant.";
            elsif Sym (X).Kind = Subprogram_Symbol then
               return N & " is called again each time, so its result here is not constant.";
            end if;
            return "";
         end;
      end Doubt;

      --  Does the same literal stand at K?
      function Is_Same (K : Natural) return Boolean is
        (K /= R.First
           and then Kind (U, K) = Kind (U, R.First)
           and then (if Kind (U, K) = Number
                     then
                       Numerals.Value (Units.Image (U, K)) = Numerals.Value (Units.Image (U, R.First))
                         and then Numerals.Value (Units.Image (U, K)) /= Numerals.Not_A_Number
                     else Value (U, K) = Value (U, R.First)));

      --  Does the expression use a declaration of the subprogram?
      function Is_Local return Boolean is
        (for some K in R.First .. R.Last - 1 =>
           Meaning (T.all, Doc, K) /= Nothing
             and then Meaning (T.all, Doc, K).U = U
             and then Sym (Meaning (T.all, Doc, K)).Tok in I.Is_At .. I.Begin_At - 1);

      procedure Work is
         Text  : constant String :=
           New_Name
           & " : constant "
           & (if Length (Of_Type) = 0 then "" else To_String (Of_Type) & " ")
           & ":= "
           & Text_Of (U, R.First, R.Last)
           & ";";
         Place : constant Natural := Trail_To (U, I.Is_At);
      begin
         P.Repeated := 0;
         Add (P, Doc, Tok (U, R.First).From, Tok (U, R.Last - 1).To, New_Name);
         if Is_Single and then Kind (U, R.First) /= Char then
            for K in I.Begin_At .. I.End_At - 1 loop
               if Is_Same (K) then
                  P.Repeated := P.Repeated + 1;
                  if Is_All then
                     Add (P, Doc, Tok (U, K).From, Tok (U, K).To, New_Name);
                  end if;
               end if;
            end loop;
         end if;
         if Is_Local then
            Insert_Inside (P, Doc, S, Text, Is_Apart => False);
         else
            Add (P, Doc, Place, Place, LF & Text);
         end if;
         P.Title := To_Unbounded_String ("Extract constant " & New_Name);
         P.Summary := To_Unbounded_String (Text);
         P.Focus := P.Base.Docs.Data (Doc).Id;
         P.Find := To_Unbounded_String (New_Name);
      end Work;
   begin
      if not Is_Set (R) then
         Refuse (P, "Put the cursor on a literal, or select an expression.");
         return;
      elsif not Is_Identifier (New_Name) then
         Refuse (P, """" & New_Name & """ is not an Ada identifier.");
         return;
      elsif S = Nothing then
         Refuse (P, "Only expressions inside a subprogram can become a constant.");
         return;
      end if;
      declare
         Taken : constant String := Is_Taken (A, Doc, S, New_Name);
      begin
         if Taken /= "" then
            Refuse (P, Taken);
            return;
         end if;
      end;
      if Is_Single and then Kind (U, R.First) = Text then
         Of_Type := To_Unbounded_String ("String");
      elsif not Is_Single or else Kind (U, R.First) /= Number then
         Of_Type := To_Unbounded_String (Type_Of_Expression);
         if Length (Of_Type) = 0 then
            Refuse (P, "Select a literal, a whole argument or the whole right-hand side of an assignment.");
            return;
         end if;
      end if;
      for K in R.First .. R.Last - 1 loop
         if Doubt (K) /= "" then
            Refuse (P, Doubt (K));
            return;
         end if;
      end loop;
      Work;
      Verify (P);
   end Extract_Constant;

   -------------
   --  Calls  --
   -------------

   procedure Toggle_Named (P : in out Plan; Doc, Position : Natural) is
      A    : Analysis renames P.Before.all;
      U    : constant Unit_Access := A.Docs.Data (Doc).U;
      K    : Integer := Token_At (U.Tree.Source, Position);
      Open : Integer;
      List : Argument_Lists.List;

      procedure Work (C : Ref) is
         Is_Named : constant Boolean := (for all I in 0 .. List.Count - 1 => List.Data (I).Is_Named);
         X        : Argument;
      begin
         if Is_Named
              and then (for some I in 0 .. List.Count - 1 =>
                          I >= Sym (C).Parameters
                            or else Sym (Parameter_Of (C, I)).Lower /= Value (U, List.Data (I).A))
         then
            Refuse (P, "The arguments are not in declaration order, so their names have to stay.");
            return;
         end if;
         for I in 0 .. List.Count - 1 loop
            X := List.Data (I);
            if Is_Named and then Has_Comment (U, X.A, X.A + 2) then
               Add (P, Doc, Tok (U, X.A).From, Tok (U, X.A).To, "");
               Add (P, Doc, Tok (U, X.A + 1).From, Tok (U, X.A + 1).To, "");
            elsif Is_Named then
               Add (P, Doc, Tok (U, X.A).From, Tok (U, X.A + 2).From, "");
            elsif not X.Is_Named and then I < Sym (C).Parameters then
               Add (P, Doc, Tok (U, X.A).From, Tok (U, X.A).From, Fragments.Image (Parameter_Of (C, I)) & " => ");
            end if;
         end loop;
         P.Title :=
           To_Unbounded_String
             ((if Is_Named then "Remove" else "Add") & " parameter names in " & Fragments.Image (C));
         P.Focus := P.Base.Docs.Data (Doc).Id;
         P.Position := From_Unit (U, Open);
      end Work;

      C : Ref;
   begin
      while K < 0 and then Size (U) > 0 and then From_Unit (U, Size (U) - 1) >= Position loop
         K := 0;
         while From_Unit (U, K) < Position loop
            K := K + 1;
         end loop;
      end loop;
      Open :=
        (if K < 0
         then -1
         elsif V (U, K + 1) = Open_Paren and then Kind (U, K) = Identifier
         then K + 1
         else Open_Around (U, (if V (U, K) = Open_Paren then K else K - 1)));
      while Open > 0 loop
         for T in 0 .. A.Worlds.Count - 1 loop
            C := Meaning (A.Worlds.Data (T).all, Doc, Open - 1);
            if C /= Nothing and then Sym (C).Parameters > 0 and then U.Flag.Data (Open - 1).Declared = None then
               Read_Arguments (U, Open, List);
               if List.Count > 0 then
                  Work (C);
                  Argument_Lists.Free (List);
                  Verify (P);
                  return;
               end if;
            end if;
         end loop;
         Open := Open_Around (U, Open - 1);
      end loop;
      Refuse (P, "Put the cursor inside a call with arguments.");
   end Toggle_Named;

   --------------------
   --  With clauses  --
   --------------------

   type Names_Array is array (Natural range <>) of Name;

   procedure Edit_Withs
     (List : in out Edit_Lists.List; U : Unit_Access; Doc : Natural; New_Names, Old : Name_Lists.List)
   is
      Withs : Place_Lists.List renames U.D.Withs;

      procedure Change (From, To : Natural; Insert : String) is
      begin
         Edit_Lists.Append (List, (Doc, From, To, To_Unbounded_String (Insert)));
      end Change;

      function Is_Gone (I : Natural) return Boolean is (Has (Old, Lower (With_Name (U, I))));

      --  Names First .. Last - 1 belong to one clause.
      procedure Clean (First, Last : Natural) is
         Clause : constant Item := U.Tree.Items.Data (Withs.Data (First).Of_What);
         A      : constant Natural := Withs.Data (First).Tokens.First;
         B      : constant Natural := Withs.Data (Last - 1).Tokens.Last;
         Kept   : Unbounded_String;
      begin
         if (for all I in First .. Last - 1 => not Is_Gone (I)) then
            return;
         elsif (for all I in First .. Last - 1 => Is_Gone (I)) then
            Change (Tok (U, Clause.A).From, Behind_Line (U, End_Of (U, Clause)), "");
         elsif Has_Comment (U, A, B - 1) then
            --  Each name goes with the comma behind it, or with the one ahead if nothing that stays follows.
            for I in First .. Last - 1 loop
               if Is_Gone (I) then
                  Change
                    (Tok (U, Withs.Data (I).Tokens.First).From, Tok (U, Withs.Data (I).Tokens.Last - 1).To, "");
                  if (for some J in I + 1 .. Last - 1 => not Is_Gone (J)) then
                     Change (Tok (U, Withs.Data (I).Tokens.Last).From, Tok (U, Withs.Data (I).Tokens.Last).To, "");
                  else
                     Change
                       (Tok (U, Withs.Data (I).Tokens.First - 1).From,
                        Tok (U, Withs.Data (I).Tokens.First - 1).To,
                        "");
                  end if;
               end if;
            end loop;
         else
            for I in First .. Last - 1 loop
               if not Is_Gone (I) then
                  Append (Kept, (if Length (Kept) = 0 then "" else ", ") & With_Name (U, I));
               end if;
            end loop;
            Change (Tok (U, A).From, Tok (U, B - 1).To, To_String (Kept));
         end if;
      end Clean;

      function Is_There (N : Name) return Boolean is
        (for some I in 0 .. Withs.Count - 1 => Lower (With_Name (U, I)) = Lower (Image (N)));

      Fresh : Names_Array (0 .. New_Names.Count - 1) := [others => Nameless];
      Count : Natural := 0;
      First : Natural := 0;
      Place : Natural;
      Text  : Unbounded_String;

      function Is_Before (X, Y : Name) return Boolean is (Image (X) < Image (Y));
      procedure Sort is new Ada.Containers.Generic_Array_Sort (Natural, Name, Names_Array, Is_Before);
   begin
      for I in 1 .. Withs.Count loop
         if I = Withs.Count or else Withs.Data (I).Of_What /= Withs.Data (First).Of_What then
            Clean (First, I);
            First := I;
         end if;
      end loop;
      for I in 0 .. New_Names.Count - 1 loop
         if not Is_There (New_Names.Data (I))
              and then (for all J in 0 .. Count - 1 => Fresh (J) /= New_Names.Data (I))
         then
            Fresh (Count) := New_Names.Data (I);
            Count := Count + 1;
         end if;
      end loop;
      if Count = 0 then
         return;
      end if;
      Sort (Fresh (0 .. Count - 1));
      for N of Fresh (0 .. Count - 1) loop
         Append (Text, (if Length (Text) = 0 then "" else [1 => LF]) & "with " & Image (N) & ";");
      end loop;
      if Withs.Count > 0 then
         Place := End_Of (U, U.Tree.Items.Data (Withs.Data (Withs.Count - 1).Of_What));
         Change (Place, Place, LF & To_String (Text));
      else
         Place :=
           (if U.D.Main_Item = None then 0 else Tok (U, First_Token (U.Tree.Items.Data (U.D.Main_Item))).From);
         Change (Place, Place, To_String (Text) & LF & LF);
      end if;
   end Edit_Withs;

   --  The order of the names in the with clauses: underscores, dots, digits, letters, no matter if capital or small
   function Is_Sorted (X, Y : Name) return Boolean is
      A : constant String := Unicode_Text.Lower (Image (X));
      B : constant String := Unicode_Text.Lower (Image (Y));

      function Rank (C : Character) return Natural is
        (case C is when '_' => 0, when '.' => 1, when others => 2 + Character'Pos (C));
   begin
      for I in 1 .. Integer'Min (A'Last, B'Last) loop
         if A (I) /= B (I) then
            return Rank (A (I)) < Rank (B (I));
         end if;
      end loop;
      return A'Last < B'Last;
   end Is_Sorted;

   --  Do two texts only differ in white space?
   function Is_Equal (X, Y : String) return Boolean is
      function Is_Blank (C : Character) return Boolean is (C in ' ' | ASCII.HT .. ASCII.CR);
      I : Positive := X'First;
      J : Positive := Y'First;
   begin
      loop
         if I > X'Last or else J > Y'Last then
            return I > X'Last and then J > Y'Last;
         elsif Is_Blank (X (I)) and then Is_Blank (Y (J)) then
            while I <= X'Last and then Is_Blank (X (I)) loop
               I := I + 1;
            end loop;
            while J <= Y'Last and then Is_Blank (Y (J)) loop
               J := J + 1;
            end loop;
         elsif X (I) = Y (J) then
            I := I + 1;
            J := J + 1;
         else
            return False;
         end if;
      end loop;
   end Is_Equal;

   procedure Organize_Withs (P : in out Plan; Doc : Natural; Shown : Analysis) is
      U               : constant Unit_Access := P.Base.Docs.Data (Doc).U;
      Withs           : Place_Lists.List renames U.D.Withs;
      At_Shown        : constant Integer := Find (Shown, P.Base.Docs.Data (Doc).Id);
      Unused, Missing : Name_Lists.List;
      Count           : Natural := 0;

      function Clause (I : Natural) return Item is (U.Tree.Items.Data (Withs.Data (I).Of_What));

      --  Can all clauses be written anew, as one row and without losing a comment?
      function Is_Plain return Boolean is
        (for all I in 0 .. Withs.Count - 1 =>
           V (U, Clause (I).A) = K_With
             and then not Has_Comment (U, Clause (I).A, Clause (I).B - 1)
             and then Is_Empty (Tok (U, Clause (I).B - 1).Trail)
             and then (I = 0
                         or else Withs.Data (I - 1).Of_What = Withs.Data (I).Of_What
                         or else (Clause (I - 1).B = Clause (I).A and then Is_Empty (Tok (U, Clause (I).A).Lead))));

      procedure Work (Names : in out Names_Array) is
         Text : Unbounded_String;
         procedure Sort is new Ada.Containers.Generic_Array_Sort (Natural, Name, Names_Array, Is_Sorted);
      begin
         Sort (Names);
         for N of Names loop
            Append (Text, (if Length (Text) = 0 then "" else [1 => LF]) & "with " & Image (N) & ";");
         end loop;
         if Withs.Count > 0 and then Is_Plain then
            if not Is_Equal (Text_Of (U, Clause (0).A, Clause (Withs.Count - 1).B), To_String (Text)) then
               Add
                 (P,
                  Doc,
                  Tok (U, Clause (0).A).From,
                  Tok (U, Clause (Withs.Count - 1).B - 1).To,
                  To_String (Text));
            end if;
         else
            Edit_Withs (P.Edits, U, Doc, New_Names => Missing, Old => Unused);
         end if;
      end Work;
   begin
      if U.Tree.Source.Problems.Count > 0 then
         Refuse (P, "Fix the syntax errors first.");
         return;
      end if;
      if At_Shown >= 0 then
         for I in 0 .. Shown.Problems.Data (At_Shown).List.Count - 1 loop
            declare
               X : Projects.Problem renames Shown.Problems.Data (At_Shown).List.Data (I);
            begin
               if X.Code = Unused_With then
                  Name_Lists.Append (Unused, Lower (Image (X.Name)));
               elsif X.Code = Missing_With then
                  Name_Lists.Append (Missing, X.Name);
               end if;
            end;
         end loop;
      end if;
      declare
         All_Names : Names_Array (0 .. Withs.Count + Missing.Count);

         --  Of two spellings the later one counts, at the place of the first.
         procedure Include (N : String) is
         begin
            for I in 0 .. Count - 1 loop
               if Lower (Image (All_Names (I))) = Lower (N) then
                  All_Names (I) := Name_Of (N);
                  return;
               end if;
            end loop;
            All_Names (Count) := Name_Of (N);
            Count := Count + 1;
         end Include;
      begin
         for I in 0 .. Withs.Count - 1 loop
            if not Has (Unused, Lower (With_Name (U, I))) then
               Include (With_Name (U, I));
            end if;
         end loop;
         for I in 0 .. Missing.Count - 1 loop
            Include (Image (Missing.Data (I)));
         end loop;
         Work (All_Names (0 .. Count - 1));
      end;
      Name_Lists.Free (Unused);
      Name_Lists.Free (Missing);
      if P.Edits.Count = 0 then
         Refuse (P, "The with clauses are already in order.");
         return;
      end if;
      P.Title := To_Unbounded_String ("Organize with clauses");
      P.Focus := P.Base.Docs.Data (Doc).Id;
      Verify (P);
   end Organize_Withs;

   ----------------------------------
   --  Bodies and new subprograms  --
   ----------------------------------

   procedure Insert_Before_End (P : in out Plan; Doc : Natural; Text : String) is
      U     : constant Unit_Access := P.Base.Docs.Data (Doc).U;
      Part  : Natural := U.Tree.Items.Data (U.D.Main_Item).Parts;
      Count : Natural := 0;
      Line  : Natural := Part;
      Place : Natural;
   begin
      --  The first line behind the declarations: begin, private or end
      while Part /= 0 loop
         if not U.Tree.Parts.Data (Part).Is_List then
            Line := Part;
            exit when Count > 1;
         end if;
         Count := Count + 1;
         Part := U.Tree.Parts.Data (Part).Next;
      end loop;
      Place := Lead_From (U, U.Tree.Parts.Data (Line).Line.First);
      Add (P, Doc, Place, Place, LF & Text & LF);
   end Insert_Before_End;

   function New_Body (Unit_Name, Text : String) return String is
     ("package body " & Unit_Name & " is" & LF & LF & Text & LF & LF & "end " & Unit_Name & ";" & LF);

   To_Do : constant String := "begin" & LF & "   null;  --  TODO: implement" & LF & "end ";

   --  Adds Text to the body of the package of Doc, or writes one. New_Body has its id afterwards.
   procedure Add_To_Body (P : in out Plan; Doc : Natural; Text : String; Id : out Name) is
      D : constant Document := P.Base.Docs.Data (Doc);
      B : Integer;
   begin
      Id := Id_Of (D.Unit_Name, In_Body, D.Board);
      B := Find (P.Before.all, Id);
      if B < 0 then
         Create (P, Id, Version_Line (D.U) & New_Body (Full_Name (D.U), Text));
      elsif not Is_Kind (Main (P.Base.Docs.Data (B).U), Package_Symbol)
              or else not Sym (Main (P.Base.Docs.Data (B).U)).Has_Members
      then
         Refuse (P, "The body of " & Full_Name (D.U) & " holds no package.");
      else
         Insert_Before_End (P, B, Text);
      end if;
   end Add_To_Body;

   procedure Create_Body (P : in out Plan; Doc : Natural; Only : Name := Nameless) is
      A     : Analysis renames P.Before.all;
      U     : constant Unit_Access := A.Docs.Data (Doc).U;
      T     : constant Target_Access := World_With (A, Doc);
      R     : Ref;
      First : Ref;
      Count : Natural := 0;
      Text  : Unbounded_String;

      function Stub (R : Ref) return String is
        (if Sym (R).Kind = Task_Symbol
         then "task body " & Fragments.Image (R) & " is" & LF & To_Do & Fragments.Image (R) & ";"
         elsif Sym (R).Is_Function
         then Signature (R) & " is" & LF & "  (raise Program_Error);  --  TODO: implement"
         else Signature (R) & " is" & LF & To_Do & Fragments.Image (R) & ";");
   begin
      if not Is_Kind (Main (U), Package_Symbol) then
         Refuse (P, "Only packages have a separate body.");
         return;
      end if;
      R := (U, First_In (U, Members_Of (Main (U))));
      while R.S /= None loop
         if Sym (R).Kind in Subprogram_Symbol | Task_Symbol
              and then Is_Open (R)
              and then Only in Nameless | Sym (R).Lower
              and then Completion (T.W.all, R) = Nothing
              and then not Is_Imported (R)
         then
            First := (if Count = 0 then R else First);
            Append (Text, (if Count = 0 then "" else [LF, LF]) & Stub (R));
            Count := Count + 1;
         end if;
         Next (R);
      end loop;
      if Count = 0 then
         Refuse (P, "Nothing here is waiting for a body.");
         return;
      end if;
      P.Title :=
        To_Unbounded_String
          (if Count = 1
           then "Create body of " & Fragments.Image (First)
           else "Create" & Count'Image & " bodies");
      P.Find := To_Unbounded_String (Fragments.Image (First));
      Add_To_Body (P, Doc, To_String (Text), P.Focus);
      Verify (P);
   end Create_Body;

   procedure Create_Subprogram (P : in out Plan; Doc : Natural; X : Projects.Problem) is
      A : Analysis renames P.Before.all;
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      T : constant Target_Access := World_With (A, Doc);
      K : constant Integer := Token_From (U, X.From);

      --  The parameters that the arguments of the call ask for, with the parentheses
      function Formals return String is
         List  : Argument_Lists.List;
         Used  : Name_Lists.List;
         Text  : Unbounded_String;
         N, Of_Type : Unbounded_String;
         First : Natural;
         R, Ty : Ref;
         Is_Name : Boolean;  --  the argument is a name, or short enough to be treated as one
      begin
         if V (U, K + 1) = Open_Paren then
            Read_Arguments (U, K + 1, List);
         end if;
         for I in 0 .. List.Count - 1 loop
            First := List.Data (I).A + (if List.Data (I).Is_Named then 2 else 0);
            R := Meaning (T.all, Doc, List.Data (I).B - 1);
            Is_Name := R /= Nothing and then List.Data (I).B - First <= 3;
            Of_Type := To_Unbounded_String ("Integer");
            N :=
              To_Unbounded_String
                (if List.Data (I).Is_Named
                 then Units.Image (U, List.Data (I).A)
                 elsif Is_Name and then Sym (R).Kind /= Literal
                 then Fragments.Image (R)
                 elsif Image (Value (U, First)) in "true" | "false"
                 then "Enable"
                 elsif Kind (U, First) = Tokens.Text
                 then "Text"
                 elsif Kind (U, First) = Number
                 then "Value"
                 else "Item");
            if Image (Value (U, First)) in "true" | "false" then
               Of_Type := To_Unbounded_String ("Boolean");
            elsif Kind (U, First) = Tokens.Text then
               Of_Type := To_Unbounded_String ("String");
            elsif Is_Name then
               Ty := Type_Of (T.W.all, R);
               if Is_Symbol (Ty)
                    and then Ty.U /= U
                    and then First_Of (Ty.U, Members_Of (Main (Ty.U)), Sym (Ty).Lower) /= None
               then
                  Of_Type := To_Unbounded_String (Full_Name (Ty.U) & "." & Fragments.Image (Ty));
               elsif Is_Set (Sym (R).Subtype_Mark) then
                  Of_Type := To_Unbounded_String (Mark_Text (R.U, Sym (R).Subtype_Mark));
               end if;
            end if;
            while Has (Used, Lower (To_String (N))) loop
               Append (N, "_" & Ada.Strings.Fixed.Trim (Integer'Image (I + 1), Ada.Strings.Both));
            end loop;
            Include (Used, Lower (To_String (N)));
            Append (Text, (if I = 0 then " (" else "; ") & To_String (N) & " : " & To_String (Of_Type));
         end loop;
         Argument_Lists.Free (List);
         Name_Lists.Free (Used);
         return (if Length (Text) = 0 then "" else To_String (Text) & ")");
      end Formals;

      --  Into every variant of the package that X.Owner is
      procedure Add_To_Package (Head, Text : String) is
         Id, Unit_Name : Name := Nameless;
      begin
         if Is_Symbol (X.Owner) and then Sym (X.Owner).Has_Full then
            Unit_Name :=
              Lower
                (if Is_Main (X.Owner)
                 then Full_Name (X.Owner.U)
                 else Fragments.Image (X.Owner));
         end if;
         for D in 0 .. A.Docs.Count - 1 loop
            if A.Docs.Data (D).Side = In_Spec
                 and then Unit_Name /= Nameless
                 and then A.Docs.Data (D).U.Name = Unit_Name
                 and then Sym (Main (A.Docs.Data (D).U)).Has_Members
            then
               Insert_Before_End (P, D, Head & ";");
               Add_To_Body (P, D, Text, Id);
               P.Focus := (if P.Focus = Nameless then Id else P.Focus);
            end if;
         end loop;
         if Id = Nameless then
            Refuse (P, """" & Fragments.Image (X.Owner) & """ is not a package of this project.");
         end if;
      end Add_To_Package;

      procedure Work is
         N     : constant String := Units.Image (U, K);
         Head  : constant String := "procedure " & N & Formals;
         Text  : constant String := Head & " is" & LF & To_Do & N & ";";
         S     : constant Ref := Enclosing (U, K);
         Place : Natural;
      begin
         P.Title := To_Unbounded_String ("Create " & Head);
         P.Find := To_Unbounded_String (N);
         if X.Code = No_Member then
            Add_To_Package (Head, Text);
            return;
         end if;
         P.Focus := P.Base.Docs.Data (Doc).Id;
         if S = Nothing then
            Refuse (P, "No enclosing subprogram.");
         elsif Sym (S).Scope = None then
            Insert_Inside (P, Doc, S, Text, Is_Apart => True);
         else
            Place := Start_Of (U, Item_Of (S));
            Add (P, Doc, Place, Place, Text & LF & LF);
         end if;
      end Work;
   begin
      if K < 0
           or else V (U, Name_Start (U, K) - 1) not in Before_Statement
           or else V (U, K + 1) not in Open_Paren | Semicolon
      then
         Refuse (P, "Only a procedure can be created from a call.");
         return;
      end if;
      Work;
      Verify (P);
   end Create_Subprogram;

end Refactorings;
