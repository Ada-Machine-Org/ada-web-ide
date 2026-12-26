--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers;
use type Ada.Containers.Hash_Type;
with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Hash;
with Ada.Unchecked_Deallocation;
with Fragments;
with Layout;
with Maps;
with Model;
use Model;
with Syntax;
with Tokens;

package body Plans is

   use Worlds;

   --  Hides that of Worlds.
   subtype Problem is Projects.Problem;

   procedure Refuse (P : in out Plan; Reason : String) is
   begin
      P.Error := To_Unbounded_String (Reason);
   end Refuse;

   procedure Add (P : in out Plan; Doc, From, To : Natural; Insert : String) is
   begin
      Edit_Lists.Append (P.Edits, (Doc, From, To, To_Unbounded_String (Insert)));
   end Add;

   procedure Create (P : in out Plan; Id : Name; Text : String) is
   begin
      New_Document_Lists.Append (P.Created, (Id, To_Unbounded_String (Text)));
   end Create;

   --  All but the documents
   procedure Copy_Settings (From : Project; To : in out Project) is
   begin
      To.Name := From.Name;
      To.Profile := From.Profile;
      for I in 0 .. From.Selected.Count - 1 loop
         Number_Lists.Append (To.Selected, From.Selected.Data (I));
      end loop;
      for I in 0 .. From.Crates.Count - 1 loop
         Name_Lists.Append (To.Crates, From.Crates.Data (I));
      end loop;
      for I in 0 .. From.Loaded.Count - 1 loop
         Number_Lists.Append (To.Loaded, From.Loaded.Data (I));
      end loop;
   end Copy_Settings;

   procedure Start (P : in out Plan; Base : Project) is
   begin
      Copy_Settings (Base, P.Base);
      for D in 0 .. Base.Docs.Count - 1 loop
         Document_Lists.Append (P.Base.Docs, Base.Docs.Data (D));
         Name_Lists.Append (P.Renamed, Nameless);
      end loop;
      P.Before := Analyse (P.Base, Is_Full => True);
   end Start;

   function Place_Of (A : Analysis; Doc : Natural; Position_Unit : Natural) return String is
     (if A.Docs.Data (Doc).U.D.Main = Model.None
      then Image (A.Docs.Data (Doc).Id)
      else Fragments.Where_Is (A.Docs.Data (Doc).U, Position_Unit));

   ---------------
   --  Applying --
   ---------------

   Shape   : Syntax.Tree;  --  of the text that is laid out just now; its lists are used again
   Changes : Layout.Edits;

   --  Lays Text out as it is stored; as it is if it has a syntax error. Text has to begin at index 1, as the result
   --  does, which New_Unit wants: a copy of a long text does not fit on the stack.
   function Laid_Out (Text : String) return String is
      Result : Unbounded_String;
      At_It  : Natural := 0;
   begin
      Tokens.Read (Shape.Source, Text);
      Syntax.Parse (Shape);
      if not Layout.Can_Format (Shape) then
         return Text;
      end if;
      Layout.Format (Shape, Layout.Canonical_Width, -1, Changes);
      for I in 0 .. Changes.List.Count - 1 loop
         declare
            E : Layout.Edit renames Changes.List.Data (I);
         begin
            Append (Result, Text (At_It + 1 .. E.From));
            for C in E.Text .. E.Text + E.Length - 1 loop
               Append (Result, Changes.Inserted.Data (C));
            end loop;
            At_It := E.To;
         end;
      end loop;
      Append (Result, Text (At_It + 1 .. Text'Last));
      return To_String (Result);
   end Laid_Out;

   function Is_Changed (Edits : Edit_Lists.List; Doc : Natural) return Boolean is
     (for some I in 0 .. Edits.Count - 1 => Edits.Data (I).Doc = Doc);

   --  Text of document Doc with its edits. Those at one place come one after the other, as they were added; an
   --  insertion goes ahead of a replacement that begins there.
   function Applied (U : Unit_Access; Edits : Edit_Lists.List; Doc : Natural) return String is
      type Numbers is array (Natural range <>) of Natural;
      type Numbers_Access is access Numbers;
      procedure Free is new Ada.Unchecked_Deallocation (Numbers, Numbers_Access);

      --  Not on the stack: a name can stand in very many places.
      Order  : Numbers_Access := new Numbers (0 .. Edits.Count - 1);
      Count  : Natural := 0;
      Result : Unbounded_String;
      At_It  : Natural := 0;

      function Is_Before (X, Y : Natural) return Boolean is
        (if Edits.Data (X).From /= Edits.Data (Y).From
         then Edits.Data (X).From < Edits.Data (Y).From
         elsif Edits.Data (X).To /= Edits.Data (Y).To
         then Edits.Data (X).To < Edits.Data (Y).To
         else X < Y);
      procedure Sort is new Ada.Containers.Generic_Array_Sort (Natural, Natural, Numbers, Is_Before);
   begin
      for I in 0 .. Edits.Count - 1 loop
         if Edits.Data (I).Doc = Doc then
            Order (Count) := I;
            Count := Count + 1;
         end if;
      end loop;
      Sort (Order (0 .. Count - 1));
      for I of Order (0 .. Count - 1) loop
         Append (Result, Fragments.Text (U, At_It, Edits.Data (I).From));
         Append (Result, Edits.Data (I).Insert);
         At_It := Edits.Data (I).To;
      end loop;
      Append (Result, Fragments.Text (U, At_It, U.Tree.Source.Text'Last));
      Free (Order);
      return To_String (Result);
   end Applied;

   --  A text of Next that belongs to the plan
   function New_Text (P : in out Plan; Text : String; Side : Sides) return Unit_Access is
      Whole : constant String := Laid_Out (Text);
   begin
      return U : constant Unit_Access := New_Unit (Whole, Is_Body => Side = In_Body, Has_Origin => True) do
         Unit_Lists.Append (P.Made, U);
      end return;
   end New_Text;

   procedure Apply (P : in out Plan) is

      procedure Put (Id : Name; Text : String) is
         D : Document := Document_Of (Id, null);
      begin
         D.U := New_Text (P, Text, D.Side);
         for I in 0 .. P.Next.Docs.Count - 1 loop
            if P.Next.Docs.Data (I).Id = Id then
               P.Next.Docs.Data (I) := D;
               return;
            end if;
         end loop;
         Document_Lists.Append (P.Next.Docs, D);
      end Put;

      function Is_Removed (Doc : Natural) return Boolean is
        (for some I in 0 .. P.Removed.Count - 1 => P.Removed.Data (I) = Doc);
   begin
      Copy_Settings (P.Base, P.Next);
      for D in 0 .. P.Base.Docs.Count - 1 loop
         declare
            Old : Document renames P.Base.Docs.Data (D);
            Id  : constant Name := (if P.Renamed.Data (D) = Nameless then Old.Id else P.Renamed.Data (D));
         begin
            if not Is_Removed (D) then
               if Is_Changed (P.Edits, D) then
                  Put (Id, Applied (Old.U, P.Edits, D));
               else
                  Document_Lists.Append (P.Next.Docs, Document_Of (Id, Old.U));
               end if;
            end if;
         end;
      end loop;
      for I in 0 .. P.Created.Count - 1 loop
         Put (P.Created.Data (I).Id, To_String (P.Created.Data (I).Text));
      end loop;
   end Apply;

   ---------------
   --  Checking --
   ---------------

   --  An error on one target, and how often it is there
   type Finding is record
      Doc, Index : Natural;  --  the problem; of several the last one
      Id         : Name;  --  of the document
      Target     : Integer;  --  -1: on none in particular
      Text       : Unbounded_String;
      Count      : Positive;
      Next       : Integer;  --  another one with the same key, or -1
   end record;
   package Finding_Lists is new Growing (Finding);

   type Findings is limited record
      List : Finding_Lists.List;
      At_Key : Maps.Map;  --  to the latest one; the others follow through Next
   end record;

   --  What a problem says. Once there is a body, "needs a body" becomes "has no matching body" for the others: that is
   --  the same problem.
   function Text_Of (P : Problem) return Unbounded_String is
     (if P.Code = No_Body
      then To_Unbounded_String ("no body " & Image (Sym (P.Sym).Lower))
      else P.Message);

   function Problem_Of (A : Analysis; F : Finding) return Problem is (A.Problems.Data (F.Doc).List.Data (F.Index));

   function Key_Of (Id : Name; Text : Unbounded_String) return Maps.Key is
     (Maps.Pair (Natural (Id) + 1, Natural (Ada.Strings.Hash (To_String (Text)) mod 2 ** 30)));

   function First_Of (F : Findings; Id : Name; Text : Unbounded_String) return Integer is
     (Integer'Max (-1, Maps.Get (F.At_Key, Key_Of (Id, Text))));

   procedure Read_Errors (A : Analysis; F : in out Findings) is

      procedure Count (Doc, Index : Natural; Target : Integer; Text : Unbounded_String) is
         Id    : constant Name := A.Docs.Data (Doc).Id;
         First : constant Integer := First_Of (F, Id, Text);
         I     : Integer := First;
      begin
         while I >= 0 loop
            if F.List.Data (I).Target = Target and then F.List.Data (I).Text = Text then
               F.List.Data (I).Count := F.List.Data (I).Count + 1;
               F.List.Data (I).Index := Index;
               return;
            end if;
            I := F.List.Data (I).Next;
         end loop;
         Finding_Lists.Append (F.List, (Doc, Index, Id, Target, Text, 1, First));
         Maps.Set (F.At_Key, Key_Of (Id, Text), F.List.Count - 1);
      end Count;

      Doc : Natural;
   begin
      for O in 0 .. A.Order.Count - 1 loop
         Doc := A.Order.Data (O);
         for I in 0 .. A.Problems.Data (Doc).List.Count - 1 loop
            declare
               X : Problem renames A.Problems.Data (Doc).List.Data (I);
            begin
               if X.Is_Warning then
                  null;
               elsif X.On = 0 then
                  Count (Doc, I, -1, Text_Of (X));
               else
                  for T in 0 .. A.Worlds.Count - 1 loop
                     if (X.On and 2 ** T) /= 0 then
                        Count (Doc, I, A.Worlds.Data (T).Target, Text_Of (X));
                     end if;
                  end loop;
               end if;
            end;
         end loop;
      end loop;
   end Read_Errors;

   procedure Free (F : in out Findings) is
   begin
      Finding_Lists.Free (F.List);
      Maps.Clear (F.At_Key);
   end Free;

   procedure Refuse_For (P : in out Plan; A : Analysis; F : Finding) is
      X : constant Problem := Problem_Of (A, F);
   begin
      Refuse (P, "This would break " & Place_Of (A, F.Doc, X.From) & ": " & To_String (X.Message) & ".");
   end Refuse_For;

   --  Refuses P if After has an error that Before has not, or has it more often in the same document.
   --  In a renaming the messages can change along with the names. There it is enough that there were as many problems
   --  of the same kind.
   type Analysis_List is array (1 .. 2) of Analysis_Access;

   procedure Compare_Errors (P : in out Plan) is
      Old, Now : Findings;

      --  The document of Next was called
      function Old_Id (Id : Name) return Name is
      begin
         for D in 0 .. P.Renamed.Count - 1 loop
            if P.Renamed.Data (D) = Id then
               return P.Base.Docs.Data (D).Id;
            end if;
         end loop;
         return Id;
      end Old_Id;

      function Is_Old (F : Finding) return Boolean is
         Id : constant Name := Old_Id (F.Id);
         I  : Integer := First_Of (Old, Id, F.Text);
      begin
         while I >= 0 loop
            if Old.List.Data (I).Text = F.Text and then Old.List.Data (I).Count >= F.Count then
               return True;
            end if;
            I := Old.List.Data (I).Next;
         end loop;
         return
           Length (P.New_Name) > 0
             and then (for some J in 0 .. Old.List.Count - 1 =>
                         Old.List.Data (J).Id = Id
                           and then Old.List.Data (J).Count >= F.Count
                           and then Problem_Of (P.Before.all, Old.List.Data (J)).Code
                                    = Problem_Of (P.After.all, F).Code);
      end Is_Old;
   begin
      Read_Errors (P.Before.all, Old);
      Read_Errors (P.After.all, Now);
      for I in 0 .. Now.List.Count - 1 loop
         if not Is_Old (Now.List.Data (I)) then
            Refuse_For (P, P.After.all, Now.List.Data (I));
            exit;
         end if;
      end loop;
      Free (Old);
      Free (Now);
   end Compare_Errors;

   --  Refuses P if a name means something else than before. Documents keep their order in a renaming, and tokens their
   --  numbers.
   procedure Compare_Meanings (P : in out Plan) is

      --  Is Y in After what X is in Before?
      function Is_Same (T : Natural; X, Y : Ref) return Boolean is
         Old : constant Ref := Canonical (P.Before.Worlds.Data (T).W.all, X);
         Now : constant Ref := Canonical (P.After.Worlds.Data (T).W.all, Y);
         D   : constant Integer := Doc_Of (P.Before.all, Old.U);
      begin
         return
           Sym (Old).Tok = Sym (Now).Tok
             and then (if D < 0 then Old.U = Now.U else D = Doc_Of (P.After.all, Now.U));
      end Is_Same;

      procedure Check (T, Doc : Natural; K : Natural) is
         X : constant Ref := Meaning (P.Before.Worlds.Data (T).all, Doc, K);
         Y : constant Ref := Meaning (P.After.Worlds.Data (T).all, Doc, K);
      begin
         if not Is_Refused (P) and then (if X = Nothing or else Y = Nothing then X /= Y else not Is_Same (T, X, Y)) then
            Refuse
              (P,
               """"
               & To_String (P.New_Name)
               & """ already means something else in "
               & Place_Of
                   (P.After.all,
                    Doc,
                    Fragments.From_Unit
                      (P.After.Docs.Data (Doc).U, Natural'Min (K, Size (P.After.Docs.Data (Doc).U) - 1)))
               & ".");
         end if;
      end Check;
   begin
      for T in 0 .. P.Before.Worlds.Count - 1 loop
         for D in 0 .. P.Before.Docs.Count - 1 loop
            if Sees (P.Before.Worlds.Data (T).all, D) then
               for A of Analysis_List'(P.Before, P.After) loop
                  for I in 0 .. A.Worlds.Data (T).Meant.Data (D).Order.Count - 1 loop
                     Check (T, D, A.Worlds.Data (T).Meant.Data (D).Order.Data (I));
                     if Is_Refused (P) then
                        return;
                     end if;
                  end loop;
               end loop;
            end if;
         end loop;
      end loop;
   end Compare_Meanings;

   procedure Verify (P : in out Plan; Same_Tokens : Boolean := False) is
   begin
      if Is_Refused (P) then
         return;
      end if;
      Apply (P);
      P.After := Analyse (P.Next, Is_Full => True);
      Compare_Errors (P);
      if Same_Tokens and then not Is_Refused (P) then
         Compare_Meanings (P);
      end if;
   end Verify;

   procedure Amend (P : in out Plan; Edits : Edit_Lists.List) is
      Old, Now : Findings;
   begin
      for D in 0 .. P.Next.Docs.Count - 1 loop
         if Is_Changed (Edits, D) then
            P.Next.Docs.Data (D).U :=
              New_Text (P, Applied (P.Next.Docs.Data (D).U, Edits, D), P.Next.Docs.Data (D).Side);
         end if;
      end loop;
      if Edits.Count > 0 then
         Free (P.After);
         P.After := Analyse (P.Next, Is_Full => True);
      end if;
      Read_Errors (P.Before.all, Old);
      Read_Errors (P.After.all, Now);
      for I in 0 .. Now.List.Count - 1 loop
         if (for all J in 0 .. Old.List.Count - 1 => Old.List.Data (J).Text /= Now.List.Data (I).Text) then
            Refuse_For (P, P.After.all, Now.List.Data (I));
            exit;
         end if;
      end loop;
      Free (Old);
      Free (Now);
   end Amend;

   procedure Free (P : in out Plan; After_Exception : Boolean := False) is
   begin
      for A of Analysis_List'(P.Before, P.After) loop
         if After_Exception and then A /= null then
            for T in 0 .. A.Worlds.Count - 1 loop
               Drop_Marks (A.Worlds.Data (T).W.all);
            end loop;
         end if;
      end loop;
      Free (P.Before);
      Free (P.After);
      for I in 0 .. P.Made.Count - 1 loop
         Drop (P.Made.Data (I).Slot);
      end loop;
      Unit_Lists.Free (P.Made);
      Free (P.Base);
      Free (P.Next);
      Edit_Lists.Free (P.Edits);
      New_Document_Lists.Free (P.Created);
      Name_Lists.Free (P.Renamed);
      Number_Lists.Free (P.Removed);
   end Free;

end Plans;
