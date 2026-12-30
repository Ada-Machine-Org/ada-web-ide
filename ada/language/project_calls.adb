--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Fragments;
with Growing;
with JSON;
use JSON;
with Maps;
with Model;
use Model;
with Moves;
with Names;
use Names;
with Numerals;
with Output;
use Output;
with Plans;
use Plans;
with Projects;
use Projects;
with Quick_Fixes;
with Refactorings;
with References;
with Targets;
with Tokens;
with Units;
use Units;
with World_Calls;
with Worlds;
use Worlds;

package body Project_Calls is

   package Analysis_Lists is new Growing (Analysis_Access);
   All_Analyses : Analysis_Lists.List;  --  by number; free ones are null and used again; 0 is no number

   function Is_Call (Name : String) return Boolean is
     (Name
        in "platform" | "limit" | "effective" | "preset" | "library" | "clashes" | "main_names" | "foreign" | "analyse"
         | "refs" | "symbols" | "occurrences" | "movable" | "fixes" | "plan" | "token" | "signatures" | "comment"
         | "where" | "number");

   procedure Drop (Number : Positive) is
   begin
      Free (All_Analyses.Data (Number));
   end Drop;

   procedure Put (R : Ref) is
   begin
      Put (if R.U = null then 0 else R.U.Slot);
      Put (R.S);
   end Put;

   procedure Put (G : References.Group) is
   begin
      Put (G.Count);
      for I in 0 .. G.Count - 1 loop
         Put (G.Data (I));
      end loop;
   end Put;

   -----------------
   --  Arguments  --
   -----------------

   procedure Read (V : JSON.Value; List : in out Name_Lists.List) is
   begin
      for I in 1 .. V.Length loop
         Name_Lists.Append (List, Name_Of (V.Item (I).Str));
      end loop;
   end Read;

   procedure Read (V : JSON.Value; P : in out Project) is
   begin
      P.Name := Name_Of (V.Item (1).Str);
      for I in 1 .. V.Item (2).Length loop
         Number_Lists.Append (P.Selected, Targets.Find (Name_Of (V.Item (2).Item (I).Str)));
      end loop;
      P.Profile := Targets.Rank (Name_Of (V.Item (3).Str));
      Read (V.Item (4), P.Crates);
      for I in 1 .. V.Item (5).Length loop
         Number_Lists.Append (P.Loaded, V.Item (5).Item (I).Int);
      end loop;
      for I in 1 .. V.Item (6).Length loop
         Document_Lists.Append
           (P.Docs,
            Document_Of (Name_Of (V.Item (6).Item (I).Item (1).Str), In_Slot (V.Item (6).Item (I).Item (2).Int)));
      end loop;
   end Read;

   --  Never null: Constraint_Error if no analysis has this number
   function Analysis_Of (V : JSON.Value) return Analysis_Access is
      N : constant Integer := V.Int;
   begin
      if N not in 1 .. All_Analyses.Count - 1 or else All_Analyses.Data (N) = null then
         raise Constraint_Error with "no analysis" & N'Image;
      end if;
      return All_Analyses.Data (N);
   end Analysis_Of;

   --  [slot, symbol], ... from element First of V on
   procedure Read (V : JSON.Value; First : Positive; G : in out References.Group) is
   begin
      for I in First .. V.Length loop
         Ref_Lists.Append (G, (In_Slot (V.Item (I).Item (1).Int), V.Item (I).Item (2).Int));
      end loop;
   end Read;

   procedure Read_Library (V : JSON.Value) is
   begin
      Clear_Library;
      for I in 1 .. V.Length loop
         Add_Crate (Name_Of (V.Item (I).Item (1).Str), V.Item (I).Item (2).Bool);
         for K in 1 .. V.Item (I).Item (3).Length loop
            Add_Spec (V.Item (I).Item (3).Item (K).Item (1).Str, In_Slot (V.Item (I).Item (3).Item (K).Item (2).Int));
         end loop;
         for K in 1 .. V.Item (I).Item (4).Length loop
            Add_File (V.Item (I).Item (4).Item (K).Str);
         end loop;
      end loop;
   end Read_Library;

   ---------------
   --  Answers  --
   ---------------

   function "+" (S : Unbounded_String) return JSON.Value is (+To_String (S));
   function "+" (N : Names.Name) return JSON.Value is (+Image (N));

   function To_Value (List : Name_Lists.List) return JSON.Value is
   begin
      return V : constant JSON.Value := New_Array do
         for I in 0 .. List.Count - 1 loop
            V.Append (+List.Data (I));
         end loop;
      end return;
   end To_Value;

   function To_Value (R : Ref) return JSON.Value is
   begin
      return V : constant JSON.Value := New_Array do
         V.Append (+R.U.Slot);
         V.Append (+R.S);
      end return;
   end To_Value;

   function To_Value (A : Analysis; P : Projects.Problem) return JSON.Value is
      On    : constant JSON.Value := New_Array;
      Count : Natural := 0;
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         if (P.On and 2 ** T) /= 0 then
            On.Append (+Targets.All_Targets.Data (A.Worlds.Data (T).Target).Id);
            Count := Count + 1;
         end if;
      end loop;
      return V : constant JSON.Value := New_Object do
         V.Set ("severity", (if P.Is_Warning then "warning" else "error"));
         V.Set ("from", P.From);
         V.Set ("to", P.To);
         V.Set ("msg", +P.Message);
         V.Set ("code", Image (P.Code));
         V.Set ("targets", On);
         if Count = A.Worlds.Count then
            V.Set ("everywhere", True);
         end if;
         if P.Tok >= 0 then
            V.Set ("tok", P.Tok);
         end if;
         if P.Name /= Nameless then
            V.Set ("name", +P.Name);
         end if;
         if P.About /= Nameless then
            V.Set ("about", +P.About);
         end if;
         if P.Crate /= Nameless then
            V.Set ("crate", +P.Crate);
         end if;
         if Is_Symbol (P.Owner) then
            V.Set ("owner", To_Value (P.Owner));
         end if;
         if Is_Symbol (P.Sym) then
            V.Set ("sym", To_Value (P.Sym));
         end if;
      end return;
   end To_Value;

   --  Keeps A and its worlds, and describes it.
   function To_Value (A : Analysis_Access; Number : Positive) return JSON.Value is
      V        : constant JSON.Value := New_Object;
      Ids      : constant JSON.Value := New_Array;
      Worlds   : constant JSON.Value := New_Array;
      Problems : constant JSON.Value := New_Array;
      Stumbled : constant JSON.Value := New_Array;
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         declare
            One    : constant JSON.Value := New_Array;
            Crates : constant JSON.Value := New_Array;
         begin
            for I in 0 .. A.Worlds.Data (T).Crates.Count - 1 loop
               Crates.Append (+A.Worlds.Data (T).Crates.Data (I));
            end loop;
            One.Append (+World_Calls.Keep (A.Worlds.Data (T).W));
            One.Append (Crates);
            Worlds.Append (One);
            Ids.Append (+Targets.All_Targets.Data (A.Worlds.Data (T).Target).Id);
         end;
      end loop;
      A.Owns_Worlds := False;
      for O in 0 .. A.Order.Count - 1 loop
         declare
            D    : constant Natural := A.Order.Data (O);
            One  : constant JSON.Value := New_Array;
            List : constant JSON.Value := New_Array;
         begin
            for I in 0 .. A.Problems.Data (D).List.Count - 1 loop
               List.Append (To_Value (A.all, A.Problems.Data (D).List.Data (I)));
            end loop;
            One.Append (+D);
            One.Append (List);
            Problems.Append (One);
         end;
      end loop;
      for I in 0 .. A.Stumbled.Count - 1 loop
         Stumbled.Append (+A.Stumbled.Data (I));
      end loop;
      V.Set ("id", Number);
      V.Set ("targets", Ids);
      V.Set ("worlds", Worlds);
      V.Set ("problems", Problems);
      V.Set ("stumbled", Stumbled);
      return V;
   end To_Value;

   function Analyse (Args : JSON.Value) return JSON.Value is
      P : Project;
      A : Analysis_Access;
      N : Positive := 1;
   begin
      Read (Args.Item (1), P);
      A := Analyse (P, Is_Full => Args.Item (2).Bool);
      Free (P);
      while N < All_Analyses.Count and then All_Analyses.Data (N) /= null loop
         N := N + 1;
      end loop;
      while All_Analyses.Count <= N loop
         Analysis_Lists.Append (All_Analyses, null);
      end loop;
      All_Analyses.Data (N) := A;
      return To_Value (A, N);
   exception
      when others =>
         Free (P);
         raise;
   end Analyse;

   procedure Put_Refs (T : World_Of_Target; Doc : Natural) is
      M : Meanings_Of_Names renames T.Meant.Data (Doc).all;
   begin
      Put (M.Order.Count);
      for I in 0 .. M.Order.Count - 1 loop
         Put (M.Order.Data (I));
         Put (M.Refs.Data (M.Order.Data (I)));
      end loop;
      for K in 0 .. M.Known.Count - 1 loop
         if M.Known.Data (K) = 1 then
            Put (K);
         end if;
      end loop;
   end Put_Refs;

   procedure Put_Occurrences (A : Analysis; Args : JSON.Value) is
      G    : References.Group;
      List : References.Occurrence_Lists.List;
   begin
      Read (Args, 2, G);
      References.Find_All (A, G, List);
      Put (G);
      Put (List.Count);
      for I in 0 .. List.Count - 1 loop
         Put (List.Data (I).Doc);
         Put (List.Data (I).Tok);
         Put (Boolean'Pos (List.Data (I).Is_Declaration) + 2 * Boolean'Pos (List.Data (I).Is_Write));
      end loop;
      Ref_Lists.Free (G);
      References.Occurrence_Lists.Free (List);
   end Put_Occurrences;

   function Clashes (Args : JSON.Value) return JSON.Value is
      Result : constant JSON.Value := New_Array;
      Files  : Maps.Map;  --  to the first crate that has it
      P      : Project;
   begin
      P.Name := Name_Of (Args.Item (1).Str);
      for C in reverse 1 .. Args.Item (3).Length loop
         for F in 1 .. Args.Item (3).Item (C).Item (2).Length loop
            Maps.Set (Files, Maps.Key (Name_Of (Args.Item (3).Item (C).Item (2).Item (F).Str)), C - 1);
         end loop;
      end loop;
      for I in 1 .. Args.Item (2).Length loop
         declare
            D   : constant Document := Document_Of (Name_Of (Args.Item (2).Item (I).Str), null);
            C   : constant Integer := Maps.Get (Files, Maps.Key (Name_Of (File_Name (D.Unit_Name, D.Side))));
            One : constant JSON.Value := New_Array;
         begin
            if C /= Maps.Absent then
               One.Append (+Integer'(I - 1));
               One.Append (+C);
               One.Append (+Is_Fixed (P, D));
               Result.Append (One);
            end if;
         end;
      end loop;
      Maps.Clear (Files);
      return Result;
   end Clashes;

   function Main_Names (Name : String) return JSON.Value is
      P : Project;
   begin
      P.Name := Name_Of (Name);
      return V : constant JSON.Value := New_Array do
         V.Append (+"Main");
         if Projects.Main_Names (P) /= "Main" then
            V.Append (+Name);
         end if;
      end return;
   end Main_Names;

   --------------------
   --  Refactorings  --
   --------------------

   function Fixes (A : Analysis; Doc, Index : Natural) return JSON.Value is
      List : Quick_Fixes.Offer_Lists.List;
   begin
      Quick_Fixes.Find_Offers (A, Doc, Index, List);
      return V : constant JSON.Value := New_Array do
         for I in 0 .. List.Count - 1 loop
            V.Append (+List.Data (I).Title);
         end loop;
         Quick_Fixes.Offer_Lists.Free (List);
      end return;
   end Fixes;

   --  Args: analysis, document there, problem, offer
   procedure Fix (P : in out Plan; Doc : Natural; Analysis, Args : JSON.Value) is
      A    : constant Analysis_Access := Analysis_Of (Analysis);
      D    : constant Natural := Args.Item (5).Int;
      List : Quick_Fixes.Offer_Lists.List;
   begin
      Quick_Fixes.Find_Offers (A.all, D, Args.Item (6).Int, List);
      if A.Docs.Data (D).U.Tree.Source.Text.all = P.Base.Docs.Data (Doc).U.Tree.Source.Text.all then
         Quick_Fixes.Fix (P, Doc, A.Problems.Data (D).List.Data (Args.Item (6).Int), List.Data (Args.Item (7).Int));
      else
         Refuse (P, "The text has changed since.");
      end if;
      Quick_Fixes.Offer_Lists.Free (List);
   end Fix;

   function To_Value (P : Plan) return JSON.Value is
      V     : constant JSON.Value := New_Object;
      Focus : constant JSON.Value := New_Object;
      Docs  : constant JSON.Value := New_Array;
      Moved : constant JSON.Value := New_Array;

      procedure Set (Name : String; S : Unbounded_String) is
      begin
         if Length (S) > 0 then
            V.Set (Name, +S);
         end if;
      end Set;
      procedure Set (Name : String; N : Integer) is
      begin
         if N >= 0 then
            V.Set (Name, N);
         end if;
      end Set;

      --  The document that had this text before, or null
      function Kept (U : Unit_Access) return JSON.Value is
        (if Doc_Of (P.Before.all, U) < 0 then Null_Value else +Doc_Of (P.Before.all, U));
   begin
      Set ("overloads", P.Overloads);
      if Is_Refused (P) then
         V.Set ("error", +P.Error);
         return V;
      end if;
      Set ("title", P.Title);
      Set ("summary", P.Summary);
      Set ("where", P.Where);
      Set ("newName", P.New_Name);
      Set ("count", P.Count);
      Set ("packages", P.Packages);
      Set ("inComments", P.In_Comments);
      Set ("others", P.Repeated);
      Focus.Set ("doc", +P.Focus);
      if Length (P.Find) > 0 then
         Focus.Set ("find", +P.Find);
      end if;
      if P.Position >= 0 then
         Focus.Set ("pos", P.Position);
      end if;
      V.Set ("focus", Focus);
      for D in 0 .. P.Renamed.Count - 1 loop
         if P.Renamed.Data (D) /= Nameless then
            declare
               One : constant JSON.Value := New_Array;
            begin
               One.Append (+P.Base.Docs.Data (D).Id);
               One.Append (+P.Renamed.Data (D));
               Moved.Append (One);
            end;
         end if;
      end loop;
      V.Set ("renamed", Moved);
      for D in 0 .. P.Next.Docs.Count - 1 loop
         declare
            One  : constant JSON.Value := New_Array;
            U    : constant Unit_Access := P.Next.Docs.Data (D).U;
            Text : constant JSON.Value := (if Kept (U).Is_Null then +U.Tree.Source.Text.all else Null_Value);
         begin
            One.Append (+P.Next.Docs.Data (D).Id);
            One.Append (Kept (U));
            One.Append (Text);
            Docs.Append (One);
         end;
      end loop;
      V.Set ("docs", Docs);
      return V;
   end To_Value;

   function Plan (Args : JSON.Value) return JSON.Value is
      Kind   : constant String := Args.Item (2).Str;
      Doc    : constant Integer := Args.Item (3).Int;
      P      : Plans.Plan;
      Base   : Project;
      Result : JSON.Value;

      function Arg (I : Positive) return JSON.Value is (Args.Item (3 + I));
   begin
      Read (Args.Item (1), Base);
      Start (P, Base);
      Free (Base);
      if Doc not in 0 .. P.Base.Docs.Count - 1 then
         Refuse (P, "This text is not part of the project.");
      elsif P.Before.Worlds.Count = 0 then
         Refuse (P, "Select a target first.");
      elsif Kind = "rename" then
         Refactorings.Rename (P, Doc, Arg (1).Int, Arg (2).Str, In_Comments => Arg (3).Bool, With_Overloads => Arg (4).Bool);
      elsif Kind = "procedure" then
         Refactorings.Extract_Procedure (P, Doc, Arg (1).Int, Arg (2).Int, Arg (3).Str);
      elsif Kind = "constant" then
         Refactorings.Extract_Constant (P, Doc, Arg (1).Int, Arg (2).Int, Arg (3).Str, Is_All => Arg (4).Bool);
      elsif Kind = "named" then
         Refactorings.Toggle_Named (P, Doc, Arg (1).Int);
      elsif Kind = "withs" then
         Refactorings.Organize_Withs (P, Doc, Analysis_Of (Arg (1)).all);
      elsif Kind = "body" then
         Refactorings.Create_Body (P, Doc);
      elsif Kind = "move" then
         Moves.Move_Subprogram (P, Doc, Arg (1).Int, Arg (2).Str);
      elsif Kind = "fix" then
         Fix (P, Doc, Arg (1), Args);
      else
         raise Constraint_Error with "no plan " & Kind;
      end if;
      Result := To_Value (P);
      Free (P);
      return Result;
   exception
      when others =>
         Free (Base);
         Free (P, After_Exception => True);
         raise;
   end Plan;

   -----------------
   --  All calls  --
   -----------------

   function Preset (Args : JSON.Value) return JSON.Value is
      Selected : Number_Lists.List;
      Crates   : Name_Lists.List;
   begin
      for I in 1 .. Args.Item (1).Length loop
         Number_Lists.Append (Selected, Targets.Find (Name_Of (Args.Item (1).Item (I).Str)));
      end loop;
      Targets.Add_Preset (Selected, Targets.Rank (Name_Of (Args.Item (2).Str)), Crates);
      return V : constant JSON.Value := To_Value (Crates) do
         Number_Lists.Free (Selected);
         Name_Lists.Free (Crates);
      end return;
   end Preset;

   function Limit (Args : JSON.Value) return JSON.Value is
      Selected : Number_Lists.List;
      R        : Targets.Limits;
   begin
      for I in 1 .. Args.Length loop
         Number_Lists.Append (Selected, Targets.Find (Name_Of (Args.Item (I).Str)));
      end loop;
      R := Targets.Limit_Of (Selected);
      Number_Lists.Free (Selected);
      return V : constant JSON.Value := New_Array do
         V.Append (+R.Max);
         V.Append (if R.By < 0 then Null_Value else +Targets.All_Targets.Data (R.By).Id);
      end return;
   end Limit;

   --  The page asks for those of a whole text at once: the package list shows them all after each letter.
   function Signatures (U : Unit_Access) return JSON.Value is
   begin
      return V : constant JSON.Value := New_Array do
         for S in 0 .. U.D.Symbols.Count - 1 loop
            V.Append (+Fragments.Signature ((U, S)));
         end loop;
      end return;
   end Signatures;

   function Handle (Name : String; Args : JSON.Value; Text : String) return JSON.Value is
      function Given return Ref is ((In_Slot (Args.Item (1).Int), Args.Item (2).Int));
      G : References.Group;
   begin
      if Name = "platform" then
         Targets.Set (Args);
      elsif Name = "limit" then
         return Limit (Args);
      elsif Name = "effective" then
         return
           +Targets.Profiles.Data
              (Targets.Effective
                 (Targets.Find (Name_Of (Args.Item (1).Str)), Targets.Rank (Name_Of (Args.Item (2).Str))));
      elsif Name = "preset" then
         return Preset (Args);
      elsif Name = "library" then
         Read_Library (Args);
      elsif Name = "clashes" then
         return Clashes (Args);
      elsif Name = "main_names" then
         return Main_Names (Args.Item (1).Str);
      elsif Name = "foreign" then
         return +Refactorings.Is_Foreign (Args.Item (1).Str);
      elsif Name = "analyse" then
         return Analyse (Args);
      elsif Name = "refs" then
         Put_Refs (Analysis_Of (Args.Item (1)).Worlds.Data (Args.Item (2).Int).all, Args.Item (3).Int);
      elsif Name = "symbols" then
         References.Read_Symbols_At (Analysis_Of (Args.Item (1)).all, Args.Item (2).Int, Args.Item (3).Int, G);
         Put (G);
         Ref_Lists.Free (G);
      elsif Name = "occurrences" then
         Put_Occurrences (Analysis_Of (Args.Item (1)).all, Args);
      elsif Name = "movable" then
         Read (Args, 2, G);
         return V : constant JSON.Value := +Moves.Is_Movable (Analysis_Of (Args.Item (1)).all, G) do
            Ref_Lists.Free (G);
         end return;
      elsif Name = "fixes" then
         return Fixes (Analysis_Of (Args.Item (1)).all, Args.Item (2).Int, Args.Item (3).Int);
      elsif Name = "plan" then
         return Plan (Args);
      elsif Name = "token" then
         declare
            Source : Tokens.Source;
            K      : Integer;
         begin
            Tokens.Read (Source, Text);
            K := Fragments.Token_At (Source, Args.Item (1).Int);
            Tokens.Free (Source);
            return +K;
         end;
      elsif Name = "signatures" then
         return Signatures (In_Slot (Args.Item (1).Int));
      elsif Name = "comment" then
         return +Fragments.Prose_Of (Given);
      elsif Name = "where" then
         return +Fragments.Where_Is (In_Slot (Args.Item (1).Int), Args.Item (2).Int);
      elsif Name = "number" then
         declare
            N : constant Numerals.Number := Numerals.Value (Args.Item (1).Str);
         begin
            return (if Numerals.Is_Finite (N) then To_Value (JSON.Number (N)) else Null_Value);
         end;
      end if;
      return Null_Value;
   end Handle;

end Project_Calls;
