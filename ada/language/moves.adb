--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Fragments;
use Fragments;
with Long_Texts;
with Maps;
with Model;
with Names;
use Names;
with Refactorings;
use Refactorings;
with Syntax;
use Syntax;
with Tokens;
use Tokens;
with Unicode_Text;
with Units;
use Units;
with Worlds;
use Worlds;

package body Moves is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use Model;

   None : constant := Model.None;
   LF   : constant Character := ASCII.LF;

   function Lower (S : String) return Name is (Name_Of (Unicode_Text.Lower (S)));

   function Is_Movable (A : Analysis; G : References.Group) return Boolean is
   begin
      if G.Count /= 1 then
         return False;
      end if;
      declare
         R : constant Ref := G.Data (0);
         D : constant Integer := Doc_Of (A, R.U);
      begin
         return
           Sym (R).Kind = Subprogram_Symbol
             and then D >= 0
             and then A.Docs.Data (D).Board = Nameless
             and then Is_Kind (Main (R.U), Package_Symbol)
             and then Sym (R).Scope /= None
             and then Sym (R).Scope = Members_Of (Main (R.U))
             and then not Sym (R).Is_Instance;
      end;
   end Is_Movable;

   --  Is X declared in the visible part of a spec?
   function Is_Public (X : Ref) return Boolean is
     (Sym (X).Scope /= None
        and then Sym (X).Scope = Members_Of (Main (X.U))
        and then not Sym (X).Is_Private
        and then not X.U.Is_Body);

   --  May the text of the unit To see what is private in Home?
   function Is_At_Home (To, Home : Name) return Boolean is (To = Home or else Is_Below (To, Home));

   function Is_Operator (U : Unit_Access; K : Integer) return Boolean is
     (V (U, K) in Minus | Plus | Star | Slash | Ampersand | Equal | Less | Greater | Not_Equal | At_Most | At_Least
        | Power | K_Mod | K_Rem | K_And | K_Or | K_Xor | K_Not | K_Abs);

   --  The declaration R as text with the names in it as they have to be written in To. What it needs with clauses for
   --  is added to Needs.
   function Moved_Text
     (P : in out Plan; T : World_Of_Target; R, Spec : Ref; To : Name; Needs : in out Name_Lists.List) return String
   is
      U      : constant Unit_Access := R.U;
      Doc    : constant Natural := Doc_Of (P.Before.all, U);
      I      : constant Item := Item_Of (R);
      Result : Unbounded_String;
      At_It  : Natural := Start_Of (U, I);
      X, C   : Ref;

      --  A.B.C stands at K: the longest part of it that is a unit
      function Longest (K : Natural) return Name is
         E : Natural := K;
      begin
         while V (U, E + 1) = Dot and then Is_Main (Meaning (T, Doc, E + 2)) loop
            E := E + 2;
         end loop;
         return Name_Of (Full_Name (Meaning (T, Doc, E).U));
      end Longest;
   begin
      for K in I.A .. I.B - 1 loop
         X := Meaning (T, Doc, K);
         C := (if X = Nothing then X else Canonical (T.W.all, X));
         if C = Nothing
              or else Kind (U, K) /= Identifier
              or else C = Spec
              or else (X.U = U and then Sym (X).Tok in I.A .. I.B - 1)
              or else V (U, K - 1) = Dot
              or else Sym (C).Kind = Component
              or else (Sym (C).Kind = Parameter and then (C.U, Sym (C).Owner) /= Spec)
         then
            null;
         elsif Is_Main (C) then
            Include (Needs, Longest (K));
         elsif not Is_Public (C) then
            if C.U.Name = Spec.U.Name or else Doc_Of (P.Before.all, C.U) >= 0 then
               Refuse
                 (P,
                  Fragments.Image (Spec)
                  & " uses """
                  & Fragments.Image (C)
                  & """, which only the body of "
                  & Full_Name (C.U)
                  & " can see.");
               return "";
            end if;
         elsif not Is_At_Home (To, C.U.Name) then
            Append (Result, Text (U, At_It, Tok (U, K).From) & Full_Name (C.U) & ".");
            At_It := Tok (U, K).From;
            Include (Needs, Name_Of (Full_Name (C.U)));
         end if;
      end loop;
      return To_String (Result) & Text (U, At_It, End_Of (U, I));
   end Moved_Text;

   --  The use type clauses for the operators that the text of R uses, and what they need with clauses for
   function Use_Types
     (P : in out Plan; T : World_Of_Target; R, Spec : Ref; To : Name; Needs : in out Name_Lists.List) return String
   is
      A      : Analysis renames P.Before.all;
      U      : constant Unit_Access := R.U;
      Doc    : constant Natural := Doc_Of (A, U);
      I      : constant Item := Item_Of (R);
      Marks  : Name_Lists.List;
      Result : Unbounded_String;
      X, C   : Ref;

      procedure Refuse (Message : String) is
      begin
         Refuse (P, Fragments.Image (Spec) & " uses " & Message);
      end Refuse;

      --  Is the component X of a record that To cannot look into?
      function Is_Hidden (X : Ref) return Boolean is
         Owner : constant Ref :=
           (if Sym (X).Kind /= Component or else Sym (X).Scope = None
            then Nothing
            else (X.U, X.U.D.Scopes.Data (Sym (X).Scope).Owner));
         Above : Ref;  --  what declares that record
      begin
         if Owner = Nothing
              or else Owner.S = None
              or else not (Sym (X).Is_Private or else Sym (Owner).Is_Private or else X.U.Is_Body)
              or else Is_At_Home (To, X.U.Name)
         then
            return False;
         end if;
         Above :=
           (if Sym (Owner).Scope = None
            then Nothing
            else (X.U, X.U.D.Scopes.Data (Sym (Owner).Scope).Owner));
         return
           not (X.U.Is_Body
                  and then Above /= Nothing
                  and then Above.S /= None
                  and then Sym (Above).Kind = Subprogram_Symbol);
      end Is_Hidden;

      --  Is the name around K an operand?
      function Is_Operand (K : Natural) return Boolean is
         E : Natural := K;
      begin
         while V (U, E + 1) = Open_Paren loop
            E := Close (U, E + 1);
         end loop;
         return
           Is_Operator (U, Name_Start (U, K) - 1)
             or else (Is_Operator (U, E + 1)
                        and then not (V (U, E + 1) = K_And and then V (U, E + 2) = K_Then)
                        and then not (V (U, E + 1) = K_Or and then V (U, E + 2) = K_Else));
      end Is_Operand;

      --  C is an operand of the type that its declaration names.
      procedure Add_Mark (C : Ref) is
         Mark : constant String := Mark_Text (C.U, Sym (C).Subtype_Mark);
         D    : constant Integer := Doc_Of (A, C.U);
         K    : Natural := Sym (C).Subtype_Mark.First;
         Root : Ref;  --  what the first part of the mark means
      begin
         while Kind (C.U, K) = Keyword loop
            K := K + 1;
         end loop;
         for W in 0 .. A.Worlds.Count - 1 loop
            Root := (if D < 0 then Nothing else Meaning (A.Worlds.Data (W).all, D, K));
            exit when Root /= Nothing;
         end loop;
         if Root = Nothing then
            null;
         elsif Is_Main (Root) then
            Include (Marks, Name_Of (Mark));
            Include (Needs, Name_Of (Full_Name (Root.U)));
         elsif Is_Public (Root) and then Doc_Of (A, Root.U) >= 0 then
            Include (Marks, Name_Of (Full_Name (Root.U) & "." & Mark));
            Include (Needs, Name_Of (Full_Name (Root.U)));
         else
            Refuse ("operators of """ & Mark & """, which is not visible outside " & Full_Name (C.U) & ".");
         end if;
      end Add_Mark;
   begin
      for K in I.A .. I.B - 1 loop
         X := Meaning (T, Doc, K);
         if X /= Nothing and then V (U, K + 1) not in Dot | Arrow then
            if Is_Hidden (X) then
               Refuse
                 ("""" & Fragments.Image (X) & """, which only package " & Full_Name (X.U) & " can see.");
            elsif Is_Operand (K) then
               C := Canonical (T.W.all, X);
               if Sym (C).Kind /= Type_Symbol and then Is_Set (Sym (C).Subtype_Mark) then
                  X := Type_Of (T.W.all, C);
                  if Is_Symbol (X) and then X.U.Name /= To then
                     Add_Mark (C);
                  end if;
               end if;
            end if;
            if Is_Refused (P) then
               exit;
            end if;
         end if;
      end loop;
      for J in 0 .. Marks.Count - 1 loop
         Append (Result, "use type " & Image (Marks.Data (J)) & ";" & LF);
      end loop;
      Name_Lists.Free (Marks);
      return To_String (Result);
   end Use_Types;

   --  Packages of the project whose specs need each other, as "A and B"; "" if there are none
   function Circle (A : Analysis) return String is
      type States is (Unseen, Open, Done);

      function Circle (W : World) return String is
         State : array (0 .. W.Specs.Count - 1) of States := [others => Unseen];
         Path  : Number_Lists.List;

         --  "" or the circle that was found
         function Visit (N : Name) return String;

         --  A with clause for A.B.C also needs A and A.B.
         function Visit_All (N : Name) return String is
            Found : constant String := (if Parent (N) = Nameless then "" else Visit_All (Parent (N)));
         begin
            return (if Found = "" then Visit (N) else Found);
         end Visit_All;

         function Visit (N : Name) return String is
            I      : constant Integer := Maps.Get (W.Spec_Of, Maps.Key (N));
            U      : Unit_Access;
            Result : Unbounded_String;
         begin
            if I = Maps.Absent or else State (I) = Done or else Doc_Of (A, W.Specs.Data (I)) < 0 then
               return "";
            elsif State (I) = Open then
               for J in 0 .. Path.Count - 1 loop
                  if Path.Data (J) = I or else Length (Result) > 0 then
                     Append
                       (Result,
                        (if Length (Result) = 0 then "" else " and ") & Full_Name (W.Specs.Data (Path.Data (J))));
                  end if;
               end loop;
               return To_String (Result);
            end if;
            State (I) := Open;
            Number_Lists.Append (Path, I);
            U := W.Specs.Data (I);
            for J in 0 .. U.D.Withs.Count - 1 loop
               declare
                  Found : constant String := Visit_All (Lower (With_Name (U, J)));
               begin
                  if Found /= "" then
                     return Found;
                  end if;
               end;
            end loop;
            Path.Count := Path.Count - 1;
            State (I) := Done;
            return "";
         end Visit;
      begin
         for I in 0 .. W.Specs.Count - 1 loop
            declare
               Found : constant String := Visit (W.Specs.Data (I).Name);
            begin
               if Found /= "" then
                  Number_Lists.Free (Path);
                  return Found;
               end if;
            end;
         end loop;
         Number_Lists.Free (Path);
         return "";
      end Circle;
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         declare
            Found : constant String := Circle (A.Worlds.Data (T).W.all);
         begin
            if Found /= "" then
               return Found;
            end if;
         end;
      end loop;
      return "";
   end Circle;

   --  Takes away the with clauses that nobody needs any more after the move.
   procedure Tidy (P : in out Plan) is

      function Was_Unused (Id, N : Name) return Boolean is
         D : constant Integer := Find (P.Before.all, Id);
      begin
         return
           D >= 0
             and then (for some I in 0 .. P.Before.Problems.Data (D).List.Count - 1 =>
                         P.Before.Problems.Data (D).List.Data (I).Code = Unused_With
                           and then P.Before.Problems.Data (D).List.Data (I).Name = N);
      end Was_Unused;

      Edits      : Edit_Lists.List;
      Gone, None : Name_Lists.List;
   begin
      for D in 0 .. P.After.Docs.Count - 1 loop
         Name_Lists.Clear (Gone);
         for I in 0 .. P.After.Problems.Data (D).List.Count - 1 loop
            declare
               X : Projects.Problem renames P.After.Problems.Data (D).List.Data (I);
            begin
               if X.Code = Unused_With and then not Was_Unused (P.After.Docs.Data (D).Id, X.Name) then
                  Include (Gone, Lower (Image (X.Name)));
               end if;
            end;
         end loop;
         if Gone.Count > 0 then
            Edit_Withs (Edits, P.After.Docs.Data (D).U, D, New_Names => None, Old => Gone);
         end if;
      end loop;
      Amend (P, Edits);
      Name_Lists.Free (Gone);
      Edit_Lists.Free (Edits);
   end Tidy;

   procedure Move_Subprogram (P : in out Plan; Doc, Position : Natural; To : String) is
      A      : Analysis renames P.Before.all;
      Goal   : constant Name := Lower (To);
      G      : References.Group;
      S, B   : Ref;  --  the declaration and what has the body, which can be the same; Nothing if there is none
      Home   : Unit_Access;  --  where S is
      T      : Target_Access;
      At_Spec : constant Integer := Find (A, Id_Of (Goal, In_Spec));  --  the documents of To, or -1
      At_Body : constant Integer := Find (A, Id_Of (Goal, In_Body));
      function Name_There return String is
        (if At_Spec >= 0 and then A.Docs.Data (At_Spec).U.D.Main /= None
         then Full_Name (A.Docs.Data (At_Spec).U)
         else To);
      Target : constant String := Name_There;

      function Is_Package (D : Natural) return Boolean is
        (Is_Kind (Main (A.Docs.Data (D).U), Package_Symbol) and then Sym (Main (A.Docs.Data (D).U)).Has_Members);

      function Is_Package_Name return Boolean is
         First : Positive := To'First;
      begin
         for I in To'First .. To'Last + 1 loop
            if I > To'Last or else To (I) = '.' then
               if not Is_Identifier (To (First .. I - 1)) then
                  return False;
               end if;
               First := I + 1;
            end if;
         end loop;
         return Is_ASCII (To);
      end Is_Package_Name;

      --  Why the subprogram cannot go there, or ""
      function Obstacle return String is
        (if Goal = Home.Name
         then Fragments.Image (S) & " is already in " & Full_Name (Home) & "."
         elsif not Is_Package_Name
         then """" & To & """ is not a package name."
         elsif Is_Foreign (To) /= ""
         then Is_Foreign (To)
         elsif Is_Main_Name (P.Base, Goal)
         then To & " is the project's procedure, not a package."
         elsif (if At_Spec >= 0
                then not Is_Package (At_Spec) or else (At_Body >= 0 and then not Is_Package (At_Body))
                else At_Body >= 0)
         then To & " is not a package."
         elsif Goal = Name_Of ("board")
         then "Board exists once per target. Portable code belongs in another package."
         else "");

      --  Would the old package be left with a body that it must not have? If nothing is in there, it goes as well.
      procedure Check_Old_Body is
         I : constant Item := B.U.Tree.Items.Data (B.U.D.Main_Item);
         Q : Natural := I.Parts;
         X : Natural;
      begin
         while Q /= 0 loop
            if B.U.Tree.Parts.Data (Q).Is_List then
               X := B.U.Tree.Parts.Data (Q).First;
               while X /= 0 loop
                  if (B.U.Tree.Parts.Data (Q).Role = Declarations
                        and then X /= Sym (B).Item
                        and then B.U.Tree.Items.Data (X).Kind not in Use_Clause | Pragma_Item)
                       or else B.U.Tree.Parts.Data (Q).Role = Statements
                  then
                     Refuse
                       (P,
                        Full_Name (Home)
                        & " would keep a body although nothing in it is declared to the outside any more. Move or "
                        & "remove the rest first.");
                     return;
                  end if;
                  X := B.U.Tree.Items.Data (X).Next;
               end loop;
            end if;
            Q := B.U.Tree.Parts.Data (Q).Next;
         end loop;
         Number_Lists.Append (P.Removed, Doc_Of (A, B.U));
      end Check_Old_Body;

      function Is_Inside (O : References.Occurrence; R : Ref) return Boolean is
        (R /= Nothing
           and then Doc_Of (A, R.U) = O.Doc
           and then O.Tok in Item_Of (R).A .. Item_Of (R).B - 1);

      procedure Change_Callers is
         List : References.Occurrence_Lists.List;
         New_With, None : Name_Lists.List;
         Done : Number_Lists.List;
         O    : References.Occurrence;
         U    : Unit_Access;

         function Has_With return Boolean is
            W : constant Segment := Withed (T.W.all, U);
         begin
            return (for some I in W.First .. W.Last - 1 => T.W.Withed_Names.Data (I) = Goal);
         end Has_With;
      begin
         References.Find_All (A, G, List);
         Name_Lists.Append (New_With, Name_Of (Target));
         for I in 0 .. List.Count - 1 loop
            O := List.Data (I);
            U := A.Docs.Data (O.Doc).U;
            if not Is_Inside (O, S) and then not Is_Inside (O, B) then
               Add
                 (P,
                  O.Doc,
                  Tok (U, Name_Start (U, O.Tok)).From,
                  Tok (U, O.Tok).To,
                  (if U.Name = Goal then "" else Target & ".") & Fragments.Image (S));
               if U.Name /= Goal and then (for all J in 0 .. Done.Count - 1 => Done.Data (J) /= O.Doc) then
                  Number_Lists.Append (Done, O.Doc);
                  if not Is_Below (U.Name, Goal) and then not Has_With then
                     Edit_Withs (P.Edits, U, O.Doc, New_Names => New_With, Old => None);
                  end if;
               end if;
            end if;
         end loop;
         References.Occurrence_Lists.Free (List);
         Name_Lists.Free (New_With);
         Number_Lists.Free (Done);
      end Change_Callers;

      --  With its comments and the empty lines behind it
      procedure Remove (R : Ref) is
         Place : Natural := End_Of (R.U, Item_Of (R));
      begin
         while Place < R.U.Tree.Source.Text'Last
                 and then R.U.Tree.Source.Text (Place + 1) in ' ' | ASCII.HT | ASCII.LF | ASCII.CR
         loop
            Place := Place + 1;
         end loop;
         Add (P, Doc_Of (A, R.U), Start_Of (R.U, Item_Of (R)), Place, "");
      end Remove;

      --  Puts Text into one side of the new package. Needs: units for which it needs with clauses
      procedure Put (Side : Sides; Text : String; Needs : Name_Lists.List) is
         D        : constant Integer := (if Side = In_Spec then At_Spec else At_Body);
         List, None : Name_Lists.List;
         Clauses  : Unbounded_String;
         W        : Segment;

         function Is_There (N : Name) return Boolean is
           (D >= 0
              and then (if Side = In_Spec
                        then False  --  Edit_Withs looks for those of the text itself
                        else (for some I in W.First .. W.Last - 1 => T.W.Withed_Names.Data (I) = N)));
      begin
         if D >= 0 and then Side = In_Body then
            W := Withed (T.W.all, A.Docs.Data (D).U);
         end if;
         for I in 0 .. Needs.Count - 1 loop
            if not Is_At_Home (Goal, Lower (Image (Needs.Data (I)))) and then not Is_There (Lower (Image (Needs.Data (I))))
            then
               Include (List, Needs.Data (I));
               Append (Clauses, "with " & Image (Needs.Data (I)) & ";" & LF);
            end if;
         end loop;
         if D >= 0 then
            Insert_Before_End (P, D, Text);
            --  The code may need a later version of Ada than the package had so far.
            declare
               From : constant Unit_Access := (if Side = In_Body then B.U else Home);
               To   : constant Unit_Access := A.Docs.Data (D).U;
            begin
               if Version_Year (To) in 1 .. Version_Year (From) - 1 then
                  Add
                    (P,
                     D,
                     Tok (To, Version_Token (To)).From,
                     Tok (To, Version_Token (To)).To,
                     Image (From, Version_Token (From)));
               end if;
            end;
            Edit_Withs (P.Edits, A.Docs.Data (D).U, D, New_Names => List, Old => None);
         elsif Side = In_Body then
            Create
              (P,
               Id_Of (Goal, In_Body),
               Version_Line (B.U) & To_String (Clauses) & LF & New_Body (Target, Text));
         else
            Create
              (P,
               Id_Of (Goal, In_Spec),
               Version_Line (Home)
               & To_String (Clauses)
               & LF
               & "package "
               & Target
               & " is"
               & LF
               & LF
               & Text
               & LF
               & LF
               & "end "
               & Target
               & ";"
               & LF);
         end if;
         Name_Lists.Free (List);
      end Put;

      Spec_Needs, Body_Needs : Name_Lists.List;

      procedure Work is
         Has_Spec  : constant Boolean := S /= B;
         Spec_Text : constant String := (if Has_Spec then Moved_Text (P, T.all, S, S, Goal, Spec_Needs) else "");
         Body_Text : constant String :=
           (if B = Nothing or else Is_Refused (P) then "" else Moved_Text (P, T.all, B, S, Goal, Body_Needs));

         --  An expression function or a null procedure needs no other declaration.
         Is_Alone  : constant Boolean := not Has_Spec and then Sym (S).Is_Complete;
      begin
         if Is_Refused (P) then
            return;
         end if;
         if B /= Nothing and then Has_Spec and then not Needs_Body (T.W.all, Home, Except => S) then
            Check_Old_Body;
            if Is_Refused (P) then
               return;
            end if;
         end if;
         Change_Callers;
         Remove (S);
         if B /= Nothing and then Has_Spec then
            Remove (B);
         end if;
         declare
            Uses     : constant String :=
              Use_Types (P, T.all, (if B = Nothing then S else B), S, Goal, Body_Needs);
            function For_Spec return String is
              (if Has_Spec then Spec_Text elsif Is_Alone then Uses & Body_Text else Signature (S) & ";");
            New_Spec : constant String := For_Spec;
         begin
            if Is_Refused (P) then
               return;
            end if;
            if not Has_Spec then
               for I in 0 .. Body_Needs.Count - 1 loop
                  Include (Spec_Needs, Body_Needs.Data (I));
               end loop;
            end if;
            Put (In_Spec, New_Spec, Spec_Needs);
            if B /= Nothing and then not Is_Alone then
               Put (In_Body, Uses & Body_Text, Body_Needs);
            end if;
         end;
         P.Title := To_Unbounded_String ("Move " & Fragments.Image (S) & " to " & Target);
         P.Focus := Id_Of (Goal, (if B = Nothing then In_Spec else In_Body));
         P.Find := To_Unbounded_String (Fragments.Image (S));
         P.Summary :=
           To_Unbounded_String
             (Full_Name (Home)
              & "."
              & Fragments.Image (S)
              & " "
              & Character'Val (16#E2#)  --  an arrow to the right, U+2192
              & Character'Val (16#86#)
              & Character'Val (16#92#)
              & " "
              & Target
              & "."
              & Fragments.Image (S));
      end Work;
   begin
      References.Read_Symbols_At (A, Doc, Position, G);
      if not Is_Movable (A, G) then
         Refuse (P, "Put the cursor on a subprogram declared in one of your packages.");
         Ref_Lists.Free (G);
         return;
      end if;
      S := G.Data (0);
      Home := S.U;
      T := World_With (A, Doc_Of (A, Home));
      B := Completion (T.W.all, S);
      if B = Nothing and then (Item_Of (S).Kind /= Subprogram or else Sym (S).Is_Complete) then
         B := S;
      end if;
      if Obstacle /= "" then
         Refuse (P, Obstacle);
      else
         Work;
      end if;
      Ref_Lists.Free (G);
      Name_Lists.Free (Spec_Needs);
      Name_Lists.Free (Body_Needs);
      Verify (P);
      if not Is_Refused (P) then
         if Circle (P.After.all) /= "" then
            Refuse (P, "This would make " & Circle (P.After.all) & " depend on each other.");
         else
            Tidy (P);
         end if;
      end if;
   end Move_Subprogram;

end Moves;
