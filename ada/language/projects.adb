--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Generic_Array_Sort;
with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;
with Fragments;
use Fragments;
with JSON.Files;
with Long_Texts;
with Numerals;
with Syntax;
use Syntax;
with Targets;
with Tokens;
use Tokens;
with Unicode_Text;

--  Contents: documents and names of files; the library; what is wrong inside a document (package Checks); clauses and
--  declarations that nobody uses; Analyse, which calls all of it; what the results are asked for.
package body Projects is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use type Maps.Key;

   None : constant := Model.None;

   procedure Free is new Ada.Unchecked_Deallocation (Crate, Crate_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Meanings_Of_Names, Meanings_Access);
   procedure Free is new Ada.Unchecked_Deallocation (World_Of_Target, Target_Access);
   procedure Free is new Ada.Unchecked_Deallocation (Problems_Of_Document, Problems_Access);
   procedure Free_Analysis is new Ada.Unchecked_Deallocation (Analysis, Analysis_Access);

   function Lower (S : String) return Name is (Name_Of (Unicode_Text.Lower (S)));

   function Is_In (M : Maps.Map; N : Name) return Boolean is
     (N /= Nameless and then Maps.Get (M, Maps.Key (N)) /= Maps.Absent);

   function Has (L : Name_Lists.List; N : Name) return Boolean is
     (for some I in 0 .. L.Count - 1 => L.Data (I) = N);
   function Has (L : Number_Lists.List; N : Integer) return Boolean is
     (for some I in 0 .. L.Count - 1 => L.Data (I) = N);

   -----------------
   --  Documents  --
   -----------------

   function Document_Of (Id : Name; U : Unit_Access) return Document is
      S     : constant String := Image (Id);
      Hash  : constant Natural := Ada.Strings.Fixed.Index (S, "#");
      At_It : constant Natural := Ada.Strings.Fixed.Index (S, "@");
      Last  : constant Natural := (if At_It > 0 then At_It else Hash) - 1;
   begin
      if Last < 1 or else S (Hash .. S'Last) not in "#spec" | "#body" then
         raise Constraint_Error with "no document " & S;
      end if;
      return
        (Id        => Id,
         Unit_Name => Name_Of (S (1 .. Last)),
         Board     => (if At_It > 0 then Name_Of (S (At_It + 1 .. Hash - 1)) else Nameless),
         Side      => (if S (Hash .. S'Last) = "#spec" then In_Spec else In_Body),
         U         => U);
   end Document_Of;

   function Id_Of (Unit_Name : Name; Side : Sides; Board : Name := Nameless) return Name is
     (Name_Of
        (Image (Unit_Name)
         & (if Board = Nameless then "" else "@" & Image (Board))
         & (if Side = In_Spec then "#spec" else "#body")));

   function Title (N : Name) return String is
      S : String := Image (N);
   begin
      for I in S'Range loop
         if S (I) in 'a' .. 'z' and then (I = S'First or else S (I - 1) in '.' | '_') then
            S (I) := Character'Val (Character'Pos (S (I)) - 32);
         end if;
      end loop;
      return S;
   end Title;

   function File_Name (Unit_Name : Name; Side : Sides) return String is
      S : String := Image (Unit_Name);
   begin
      for C of S loop
         C := (if C = '.' then '-' else C);
      end loop;
      if S'Length > 1 and then S (1) in 'a' | 'g' | 'i' | 's' and then S (2) = '-' then
         S (2) := '~';
      end if;
      return S & (if Side = In_Spec then ".ads" else ".adb");
   end File_Name;

   function Is_Main_Name (P : Project; N : Name) return Boolean is
     (N = Name_Of ("main") or else N = Lower (Image (P.Name)));

   function Main_Names (P : Project) return String is
     (if Lower (Image (P.Name)) = Name_Of ("main") then "Main" else "Main or " & Image (P.Name));

   function Is_Fixed (P : Project; D : Document) return Boolean is
     (D.Board /= Nameless or else Is_Main_Name (P, D.Unit_Name));

   procedure Free (P : in out Project) is
   begin
      Number_Lists.Free (P.Selected);
      Name_Lists.Free (P.Crates);
      Number_Lists.Free (P.Loaded);
      Document_Lists.Free (P.Docs);
   end Free;

   ---------------
   --  Library  --
   ---------------

   Crate_At : Maps.Map;  --  slot of a spec to the index of its crate

   procedure Clear_Library is
   begin
      for I in 0 .. Library.Count - 1 loop
         Unit_Lists.Free (Library.Data (I).Specs);
         Maps.Clear (Library.Data (I).Roots);
         Maps.Clear (Library.Data (I).Files);
         Free (Library.Data (I));
      end loop;
      Crate_Lists.Clear (Library);
      Maps.Clear (Crate_At);
   end Clear_Library;

   procedure Add_Crate (Name : Names.Name; Is_Loaded : Boolean) is
   begin
      Crate_Lists.Append (Library, new Crate'(Name => Name, Is_Loaded => Is_Loaded, others => <>));
   end Add_Crate;

   --  a-b.ads holds A.B, whose first part is A.
   procedure Add_Spec (File : String; U : Unit_Access) is
      C    : Crate renames Library.Data (Library.Count - 1).all;
      Dash : constant Natural := Ada.Strings.Fixed.Index (File, "-");
      Last : constant Natural :=
        (if Dash > 0
         then Dash - 1
         elsif File'Length > 4 and then File (File'Last - 3 .. File'Last) = ".ads"
         then File'Last - 4
         else File'Last);
   begin
      Unit_Lists.Append (C.Specs, U);
      Maps.Set (C.Roots, Maps.Key (Name_Of (File (File'First .. Last))), 1);
      Maps.Set (Crate_At, Maps.Key (U.Slot), Library.Count - 1);
   end Add_Spec;

   procedure Add_File (File : String) is
   begin
      Maps.Set (Library.Data (Library.Count - 1).Files, Maps.Key (Name_Of (File)), 1);
   end Add_File;

   function Crate_Of (U : Unit_Access) return Crate_Access is
      I : constant Integer := Maps.Get (Crate_At, Maps.Key (U.Slot));
   begin
      return (if I = Maps.Absent then null else Library.Data (I));
   end Crate_Of;

   ----------------
   --  Problems  --
   ----------------

   function Image (C : Problem_Codes) return String is
     (case C is
         when Syntax_Error  => "syntax",
         when Wrong_Unit    => "unit",
         when Crate_Name    => "crate-name",
         when No_Unit       => "no-unit",
         when No_Param      => "no-param",
         when Missing_With  => "missing-with",
         when Undefined     => "undefined",
         when No_Member     => "no-member",
         when Out_Of_Range  => "range",
         when Needs_Runtime => "runtime",
         when Other_Target  => "other-target",
         when Other_Crate   => "crate",
         when Text_IO       => "text-io",
         when Extra_Body    => "extra-body",
         when No_Body       => "no-body",
         when Duplicate     => "duplicate",
         when Not_Pure      => "pure",
         when No_Board      => "no-board",
         when Crate_Target  => "crate-target",
         when Unused_With   => "unused-with",
         when Unused        => "unused");

   --  A number as JavaScript writes it: in full below 1.0E21, else as 1.5e+21
   function Image (N : Numerals.Number) return String is
      S      : constant String := JSON.Files.Image (JSON.To_Value (JSON.Number (N)));
      E      : constant Natural := Ada.Strings.Fixed.Index (S, "E");
      Digit  : String (1 .. S'Length);
      Count  : Natural := 0;
      Used   : Natural := 1;
      Power  : Natural;
   begin
      if E = 0 then
         return S;
      end if;
      Power := Natural'Value (S (E + 1 .. S'Last));
      for C of S (S'First .. E - 1) loop
         if C in '0' .. '9' then
            Count := Count + 1;
            Digit (Count) := C;
            Used := (if C = '0' then Used else Count);
         end if;
      end loop;
      if Power < 21 then
         return Digit (1 .. Used) & [1 .. Power + 1 - Used => '0'];
      end if;
      return
        Digit (1 .. 1)
        & (if Used > 1 then "." & Digit (2 .. Used) else "")
        & "e+"
        & Ada.Strings.Fixed.Trim (Power'Image, Ada.Strings.Both);
   end Image;

   --  World: its number, or -1 if the problem does not depend on a target. The same problem on another target is only
   --  noted there.
   procedure Add (A : in out Analysis; Doc : Natural; P : Problem; World : Integer) is
      On   : constant Target_Set := (if World < 0 then 0 else 2 ** World);
      List : Problem_Lists.List renames A.Problems.Data (Doc).List;
   begin
      if List.Count = 0 then
         Number_Lists.Append (A.Order, Doc);
      end if;
      for I in 0 .. List.Count - 1 loop
         if List.Data (I).From = P.From and then List.Data (I).Message = P.Message then
            List.Data (I).On := List.Data (I).On or On;
            return;
         end if;
      end loop;
      Problem_Lists.Append (List, (P with delta On => On));
   end Add;

   function New_Problem (Code : Problem_Codes; From, To : Natural; Message : String) return Problem is
     ((Code => Code, From => From, To => To, Message => To_Unbounded_String (Message), others => <>));

   --  About tokens A .. B
   function On_Tokens (U : Unit_Access; Code : Problem_Codes; A, B : Natural; Message : String) return Problem is
     (New_Problem (Code, From_Unit (U, A), To_Unit (U, B), Message));

   --  About the declaration R
   function On_Symbol (Code : Problem_Codes; R : Ref; Message : String) return Problem is
     ((On_Tokens (R.U, Code, Sym (R).Tok, Sym (R).Tok, Message) with delta Sym => R));

   --  About the library unit of U, or the beginning of the text if there is none
   function On_Main (U : Unit_Access; Code : Problem_Codes; Message : String) return Problem is
     (if U.D.Main = None
      then New_Problem (Code, 0, 0, Message)
      else On_Tokens (U, Code, Sym (Main (U)).Tok, Sym (Main (U)).Tok, Message));

   function Has_Errors (U : Unit_Access) return Boolean is (U.Tree.Source.Problems.Count > 0);

   --  The name in a with clause as it is written, without blanks
   function With_Name (U : Unit_Access; I : Natural) return String is
     (Joined (U.Tree.Source, U.D.Withs.Data (I).Tokens.First, U.D.Withs.Data (I).Tokens.Last));

   function Is_In_With (U : Unit_Access; K : Natural) return Boolean is
     (for some I in 0 .. U.D.Withs.Count - 1 =>
        K in U.D.Withs.Data (I).Tokens.First .. U.D.Withs.Data (I).Tokens.Last - 1);

   --------------
   --  Bodies  --
   --------------

   --  Is the body of this subprogram written in another language? Either with the aspect Import, or in the older form
   --  pragma Import (C, Name, "name");
   function Is_Imported (R : Ref) return Boolean is
      U : Unit_Access renames R.U;
      I : constant Item := Item_Of (R);
      N : constant Name := Name_Of ("import");
   begin
      if (for some K in I.A .. I.B - 1 => Value (U, K) = N) then
         return True;
      end if;
      for K in I.B .. Size (U) - 6 loop
         if V (U, K) = K_Pragma and then (Value (U, K + 1) = N or else V (U, K + 1) = K_Interface) then
            for J in K + 3 .. Size (U) - 1 loop
               exit when V (U, J) = Semicolon;
               if (if Kind (U, J) in Text | Char then Lower (Units.Image (U, J)) else Value (U, J)) = Sym (R).Lower
                    and then Kind (U, J) /= Number
               then
                  return True;
               end if;
            end loop;
         end if;
      end loop;
      return False;
   end Is_Imported;

   --  A subprogram that has to have a body somewhere
   function Is_Open (R : Ref) return Boolean is
     (Sym (R).Side = In_Spec
        and then not Sym (R).Is_Complete
        and then not Sym (R).Is_Abstract
        and then not Sym (R).Is_Instance
        and then not Item_Of (R).Is_Renaming);

   function Needs_Body (W : World; Spec : Unit_Access; Except : Ref := Nothing) return Boolean is
      pragma Unreferenced (W);

      function Is_Unfinished (R : Ref) return Boolean is
         X : Ref := (R.U, First_Of (R.U, Sym (R).Scope, Sym (R).Lower));
      begin
         while X.S /= None loop
            if Is_Set (Sym (X).Definition) then
               return False;
            end if;
            X.S := Sym (X).Next_Same;
         end loop;
         return True;
      end Is_Unfinished;

      function Is_Needed (Scope : Integer) return Boolean is
         R : Ref := (Spec, First_In (Spec, Scope));
      begin
         while R.S /= None loop
            if R /= Except
                 and then (case Sym (R).Kind is
                             when Subprogram_Symbol =>
                               Is_Open (R) and then not Sym (R).Is_Formal and then not Is_Imported (R),
                             when Task_Symbol | Protected_Symbol => Sym (R).Side = In_Spec,
                             when Package_Symbol =>
                               Sym (R).Has_Members and then not Sym (R).Is_Instance and then Is_Needed (Sym (R).Inside),
                             when Type_Symbol =>
                               not Is_Set (Sym (R).Definition) and then Is_Unfinished (R),
                             when others => False)
            then
               return True;
            end if;
            Next (R);
         end loop;
         return False;
      end Is_Needed;

      Elaborate_Body : constant Name := Name_Of ("elaborate_body");
   begin
      return
        Spec.D.Main = None
          or else not Sym (Main (Spec)).Has_Members
          or else (for some K in 0 .. Size (Spec) - 1 => Value (Spec, K) = Elaborate_Body)
          or else Is_Needed (Sym (Main (Spec)).Inside);
   end Needs_Body;

   --------------
   --  Checks  --
   --------------

   --  What is wrong inside document Doc
   package Checks is

      --  The project knows packages and one procedure; the text may not contradict that. Does not depend on a target.
      procedure Check_Kind (A : in out Analysis; P : Project; Doc : Natural);

      --  Constructs that the runtime of this rank cannot run
      procedure Check_Runtime (A : in out Analysis; Doc : Natural; World : Natural; Rank : Integer);

      --  Every declaration that needs a body has one, and every body matches.
      procedure Check_Bodies (A : in out Analysis; Doc : Natural; World : Natural);

      --  Two declarations of one name where only one is allowed
      procedure Check_Duplicates (A : in out Analysis; Doc : Natural; World : Natural);

      --  A pure package may depend on pure packages only.
      procedure Check_Purity (A : in out Analysis; Doc : Natural; World : Natural);

   end Checks;

   --  What is wrong inside a variant of Board concerns its own target, and only while that is selected.
   procedure Add_Place (A : in out Analysis; Doc : Natural; P : Problem) is
      Board : constant Name := A.Docs.Data (Doc).Board;
   begin
      if Board = Nameless then
         Add (A, Doc, P, -1);
         return;
      end if;
      for I in 0 .. A.Worlds.Count - 1 loop
         if Targets.All_Targets.Data (A.Worlds.Data (I).Target).Id = Board then
            Add (A, Doc, P, I);
            return;
         end if;
      end loop;
   end Add_Place;

   package body Checks is

      procedure Check_Kind (A : in out Analysis; P : Project; Doc : Natural) is
         D       : Document renames A.Docs.Data (Doc);
         U       : constant Unit_Access := D.U;
         Is_Main : constant Boolean := Is_Main_Name (P, D.Unit_Name);
         Want    : constant String :=
           (if Is_Main then "procedure " elsif D.Side = In_Body then "package body " else "package ")
           & Title (D.Unit_Name);

         function On_Unit (Message : String) return Problem is (On_Main (U, Wrong_Unit, Message));

         I     : Natural;
         Count : Natural := 0;
      begin
         if U.D.Main = None then
            Add_Place (A, Doc, On_Unit ("this has to hold " & Want));
         else
            declare
               M : Symbol renames Sym (Main (U)).all;
            begin
               if M.Kind /= (if Is_Main then Subprogram_Symbol else Package_Symbol)
                    or else (not Is_Main and then M.Side /= D.Side and then not M.Is_Instance)
               then
                  Add
                    (A,
                     Doc,
                     On_Unit
                       (if Is_Main
                        then Title (D.Unit_Name) & " has to be the project's one procedure"
                        else "only packages may be added here; subprograms go inside " & Title (D.Unit_Name)),
                     -1);
               elsif Is_Main
                       and then (M.Is_Function
                                   or else M.Parameters > 0
                                   or else M.Is_Generic
                                   or else M.Is_Instance
                                   or else M.Side /= In_Body)
               then
                  Add_Place
                    (A,
                     Doc,
                     On_Unit
                       (Title (D.Unit_Name)
                        & " is where the program starts: a procedure with a body and without parameters"));
               elsif U.Name /= D.Unit_Name then
                  Add (A, Doc, On_Unit ("this is " & Want & "; rename it with F2 so that everything follows"), -1);
               end if;
            end;
         end if;
         I := U.Tree.First;
         while I /= 0 loop
            if U.Tree.Items.Data (I).Kind not in With_Clause | Use_Clause | Pragma_Item | Error then
               Count := Count + 1;
               if Count = 2 then
                  Add
                    (A,
                     Doc,
                     On_Tokens
                       (U,
                        Wrong_Unit,
                        U.Tree.Items.Data (I).A,
                        U.Tree.Items.Data (I).A,
                        "one package at a time: add another one in the package list"),
                     -1);
                  exit;
               end if;
            end if;
            I := U.Tree.Items.Data (I).Next;
         end loop;
      end Check_Kind;

      procedure Check_Runtime (A : in out Analysis; Doc : Natural; World : Natural; Rank : Integer) is
         U         : constant Unit_Access := A.Docs.Data (Doc).U;
         Has_Tasks : constant Boolean := Rank >= Targets.Tasking_Rank;
         Ada_Name  : constant Name := Name_Of ("ada");
         Text_IO   : constant Name := Name_Of ("text_io");

         procedure Report (From, To : Natural; About, Message : String) is
         begin
            Add
              (A, Doc, (On_Tokens (U, Needs_Runtime, From, To, Message) with delta About => Name_Of (About)), World);
         end Report;

         function Is_Library (N : Name; Library : String) return Boolean is
           (N = Name_Of (Library) or else Is_Below (N, Name_Of (Library)));
      begin
         for K in 0 .. Size (U) - 1 loop
            if Kind (U, K) /= Keyword then
               if Value (U, K) = Text_IO and then Value (U, K - 2) = Ada_Name and then Is_In_With (U, K) then
                  Add
                    (A,
                     Doc,
                     (On_Tokens
                        (U,
                         Projects.Text_IO,
                         K - 2,
                         K,
                         "Ada.Text_IO is a debug-probe channel here and will not reach the serial monitor")
                      with delta Is_Warning => True),
                     World);
               end if;
            elsif not Has_Tasks then
               case V (U, K) is
                  when K_Task | K_Protected =>
                     if V (U, K + 1) /= K_Body and then V (U, K - 1) /= K_End then
                        Report
                          (K,
                           K,
                           (if V (U, K) = K_Task then "tasks" else "protected"),
                           (if V (U, K) = K_Task then "tasks need" else "protected objects need")
                           & " the light-tasking runtime");
                     end if;
                  when K_Delay =>
                     if V (U, K + 1) /= K_Until then
                        Report
                          (K,
                           K,
                           "delay",
                           """delay"" needs the light-tasking runtime; without it, use Board.Delays.Delay_Ms");
                     end if;
                  when K_Until =>
                     Report
                       (Integer'Max (0, K - 1), K, "clock", """delay until"" needs the light-tasking runtime");
                  when others =>
                     null;
               end case;
            end if;
         end loop;
         for I in 0 .. U.D.Withs.Count - 1 loop
            if Rank < Targets.Embedded_Rank and then Is_Library (Lower (With_Name (U, I)), "ada.finalization") then
               Report
                 (U.D.Withs.Data (I).Tokens.First,
                  U.D.Withs.Data (I).Tokens.Last - 1,
                  "finalization",
                  With_Name (U, I) & " needs the embedded runtime");
            end if;
         end loop;
         for I in 0 .. U.D.Withs.Count - 1 loop
            if not Has_Tasks
                 and then (Is_Library (Lower (With_Name (U, I)), "ada.real_time")
                             or else Is_Library (Lower (With_Name (U, I)), "ada.synchronous_task_control"))
            then
               Report
                 (U.D.Withs.Data (I).Tokens.First,
                  U.D.Withs.Data (I).Tokens.Last - 1,
                  "clock",
                  With_Name (U, I) & " needs the light-tasking runtime");
            end if;
         end loop;
      end Check_Runtime;

      procedure Check_Bodies (A : in out Analysis; Doc : Natural; World : Natural) is
         D : Document renames A.Docs.Data (Doc);
         U : constant Unit_Access := D.U;
         W : constant World_Access := A.Worlds.Data (World).W;
         S : Unit_Access;
         R : Ref;
      begin
         if U.D.Main = None or else Sym (Main (U)).Kind /= Package_Symbol then
            return;
         elsif D.Side = In_Body then
            S := Spec (W.all, U.Name);
            if S /= null and then not Has_Errors (S) and then not Needs_Body (W.all, S) then
               Add
                 (A,
                  Doc,
                  On_Main (U, Extra_Body, "package " & Full_Name (U) & " declares nothing that needs a body"),
                  World);
            end if;
            return;
         elsif Sym (Main (U)).Is_Instance or else not Sym (Main (U)).Has_Members then
            return;
         end if;
         R := (U, First_In (U, Sym (Main (U)).Inside));
         while R.S /= None loop
            if Sym (R).Kind in Subprogram_Symbol | Task_Symbol | Protected_Symbol
                 and then Is_Open (R)
                 and then Completion (W.all, R) = Nothing
                 and then not Is_Imported (R)
            then
               Add
                 (A,
                  Doc,
                  On_Symbol
                    (No_Body,
                     R,
                     (if Body_Unit (W.all, U.Name) /= null
                      then """" & Fragments.Image (R) & """ has no matching body"
                      else "package " & Full_Name (U) & " needs a body for """ & Fragments.Image (R) & """")),
                  World);
            end if;
            Next (R);
         end loop;
      end Check_Bodies;

      procedure Check_Duplicates (A : in out Analysis; Doc : Natural; World : Natural) is
         U : constant Unit_Access := A.Docs.Data (Doc).U;
         W : Worlds.World renames A.Worlds.Data (World).W.all;

         function Has_Overloads (R : Ref) return Boolean is (Sym (R).Kind in Subprogram_Symbol | Literal);

         --  Are the marks written with the same tokens?
         function Is_Same (X, Y : Ref) return Boolean is
            P : constant Token_Range := Sym (X).Subtype_Mark;
            Q : constant Token_Range := Sym (Y).Subtype_Mark;
         begin
            return
              Is_Set (P) = Is_Set (Q)
                and then P.Last - P.First = Q.Last - Q.First
                and then (for all I in P.First .. P.Last - 1 =>
                            Value (X.U, I) = Value (Y.U, Q.First + I - P.First));
         end Is_Same;

         function Has_Same_Profile (X, Y : Ref) return Boolean is
           (Sym (X).Parameters = Sym (Y).Parameters
              and then Sym (X).Is_Function = Sym (Y).Is_Function
              and then (for all I in 0 .. Sym (X).Parameters - 1 =>
                          Is_Same (Parameter_Of (X, I), Parameter_Of (Y, I)))
              and then (not Sym (X).Is_Function or else Is_Same (X, Y)));

         function Clash (X, Y : Ref) return Boolean is
           (Canonical (W, X) /= Canonical (W, Y)
              and then Completion (W, X) /= Y
              and then Completion (W, Y) /= X
              and then not (Has_Overloads (X)
                              and then Has_Overloads (Y)
                              and then (Sym (X).Kind /= Sym (Y).Kind
                                          or else Sym (X).Kind = Literal
                                          or else not Has_Same_Profile (X, Y))));

         --  R is not the first of its name; First is.
         function Is_Repeated (R, First : Ref) return Boolean is
            X : Ref := First;
         begin
            while X /= R loop
               if Sym (X).Kind /= Label_Symbol and then Clash (X, R) then
                  return True;
               end if;
               X.S := Sym (X).Next_Same;
            end loop;
            return False;
         end Is_Repeated;

         --  Is a name of a body declared in the spec too? Scope: that of the spec
         function Is_In_Spec (R : Ref; Spec : Unit_Access; Scope : Integer) return Boolean is
            X : Ref := (Spec, (if Spec = null then None else First_Of (Spec, Scope, Sym (R).Lower)));
         begin
            while X.S /= None loop
               if Clash (X, R) then
                  return True;
               end if;
               X.S := Sym (X).Next_Same;
            end loop;
            return False;
         end Is_In_Spec;

         First, R, Owner, Declared : Ref;
      begin
         for S in 0 .. U.D.Scopes.Count - 1 loop
            Owner := (U, U.D.Scopes.Data (S).Owner);
            Declared := Nothing;
            if Owner.S /= None and then Sym (Owner).Kind in Package_Symbol | Protected_Symbol | Task_Symbol then
               Declared := Canonical (W, Owner);
               if Declared = Owner or else not Sym (Declared).Has_Members then
                  Declared := Nothing;
               end if;
            end if;
            First := (U, U.D.Scopes.Data (S).First);
            while First.S /= None loop
               R := First;
               while Sym (First).Is_First and then R.S /= None loop
                  if (if Sym (R).Kind = Component
                        and then Item_Of (R).Kind = Plain
                        and then Sym (First).Next_Same /= None
                      then R /= First
                      else
                        Sym (R).Kind /= Label_Symbol
                          and then (Is_Repeated (R, First)
                                      or else (Declared /= Nothing
                                                 and then Is_In_Spec (R, Declared.U, Sym (Declared).Inside))))
                  then
                     Add
                       (A,
                        Doc,
                        On_Symbol (Duplicate, R, """" & Fragments.Image (R) & """ is already declared here"),
                        World);
                  end if;
                  R.S := Sym (R).Next_Same;
               end loop;
               Next (First);
            end loop;
         end loop;
      end Check_Duplicates;

      procedure Check_Purity (A : in out Analysis; Doc : Natural; World : Natural) is
         type Levels is (Neither, Preelaborate, Pure);

         --  In an aspect ahead of `is`, or in a pragma
         function Level_Of (X : Unit_Access) return Levels is
            Names  : constant array (Levels) of Name :=
              [Nameless, Name_Of ("preelaborate"), Name_Of ("pure")];
            Is_Head : Boolean := (for some K in 0 .. Size (X) - 1 => Tokens.Is_Keyword (X.Tree.Source, K, K_Is));
         begin
            return R : Levels := Neither do
               for K in 0 .. Size (X) - 1 loop
                  Is_Head := Is_Head and then not Tokens.Is_Keyword (X.Tree.Source, K, K_Is);
                  if Kind (X, K) = Identifier and then (Is_Head or else V (X, K - 1) = K_Pragma) then
                     for L in Preelaborate .. Pure loop
                        R := (if Value (X, K) = Names (L) then Levels'Max (R, L) else R);
                     end loop;
                  end if;
               end loop;
            end return;
         end Level_Of;

         U   : constant Unit_Access := A.Docs.Data (Doc).U;
         W   : Worlds.World renames A.Worlds.Data (World).W.all;
         S   : constant Unit_Access := Spec (W, U.Name);
         X   : Unit_Access;
         Own : Levels;
      begin
         if S = null or else Sym (Main (U)).Kind /= Package_Symbol then
            return;
         end if;
         Own := Level_Of (S);
         if Own = Neither then
            return;
         end if;
         for I in 0 .. U.D.Withs.Count - 1 loop
            X := Spec (W, Lower (With_Name (U, I)));
            if X /= null and then Level_Of (X) < Own then
               Add
                 (A,
                  Doc,
                  On_Tokens
                    (U,
                     Not_Pure,
                     U.D.Withs.Data (I).Tokens.First,
                     U.D.Withs.Data (I).Tokens.Last - 1,
                     Full_Name (S)
                     & " is "
                     & (if Own = Pure then "Pure" else "Preelaborate")
                     & ", but "
                     & With_Name (U, I)
                     & " is not"),
                  World);
            end if;
         end loop;
      end Check_Purity;

   end Checks;

   --------------------------------
   --  With clauses nobody uses  --
   --------------------------------

   --  Does document Doc, in world T, use the unit of its with clause number I? A clause of a spec also serves the body
   --  and the child packages.
   function Is_Used (A : Analysis; T : World_Of_Target; Doc : Natural; I : Natural) return Boolean is
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      N : constant Name := Lower (With_Name (U, I));
      R : constant Token_Range := U.D.Withs.Data (I).Tokens;

      --  The unit is not here: is its name written outside of the clauses?
      function Is_Written (X : Unit_Access) return Boolean is
         function Is_Here (K : Natural) return Boolean is
           (for all J in 0 .. (R.Last - R.First - 1) / 2 => Value (X, K + 2 * J) = Value (U, R.First + 2 * J));
      begin
         return
           (for some K in 0 .. Size (X) - 1 =>
              Value (X, K) = Value (U, R.First) and then Is_Here (K) and then not Is_In_With (X, K));
      end Is_Written;

      function Is_Meant (X : Unit_Access) return Boolean is
         D : constant Integer := Doc_Of (A, X);
         M : constant Ref := Main (Spec (T.W.all, N));
      begin
         return
           D >= 0
             and then Sees (T, D)
             and then (for some J in 0 .. T.Meant.Data (D).Order.Count - 1 =>
                         Meaning (T, D, T.Meant.Data (D).Order.Data (J)) = M
                           and then not Is_In_With (X, T.Meant.Data (D).Order.Data (J)));
      end Is_Meant;

      function Has_With (X : Unit_Access) return Boolean is
        (for some J in 0 .. X.D.Withs.Count - 1 => Lower (With_Name (X, J)) = N);

      function Serves (L : Unit_Lists.List) return Boolean is
        (for some J in 0 .. L.Count - 1 =>
           L.Data (J) /= U
             and then Doc_Of (A, L.Data (J)) >= 0
             and then (L.Data (J).Name = U.Name or else Is_Below (L.Data (J).Name, U.Name))
             and then not Has_With (L.Data (J))
             and then Is_Meant (L.Data (J)));
   begin
      if N = Nameless then
         return False;  --  as in `with , A;`
      elsif Is_Predefined (First_Part (N)) or else Spec (T.W.all, N) = null then
         return
           Is_Written (U)
             or else (A.Docs.Data (Doc).Side = In_Spec
                        and then (for some J in 0 .. T.W.Bodies.Count - 1 =>
                                    T.W.Bodies.Data (J).Name = U.Name and then Is_Written (T.W.Bodies.Data (J))));
      end if;
      return
        Is_Meant (U)
          or else (A.Docs.Data (Doc).Side = In_Spec
                     and then (Serves (T.W.Bodies) or else Serves (T.W.Specs)));
   end Is_Used;

   procedure Check_Withs (A : in out Analysis; Doc : Natural) is
      U : constant Unit_Access := A.Docs.Data (Doc).U;

      function Is_Used (I : Natural) return Boolean is
        (for some T in 0 .. A.Worlds.Count - 1 =>
           Sees (A.Worlds.Data (T).all, Doc) and then Is_Used (A, A.Worlds.Data (T).all, Doc, I));
   begin
      if Has_Errors (U)
           or else U.D.Main = None
           or else (for all T in 0 .. A.Worlds.Count - 1 => not Sees (A.Worlds.Data (T).all, Doc))
      then
         return;
      end if;
      for I in 0 .. U.D.Withs.Count - 1 loop
         if not Is_Used (I) then
            Add
              (A,
               Doc,
               (On_Tokens
                  (U,
                   Unused_With,
                   U.D.Withs.Data (I).Tokens.First,
                   U.D.Withs.Data (I).Tokens.Last - 1,
                   "with " & With_Name (U, I) & " is not used")
                with delta Is_Warning => True, Name => Name_Of (With_Name (U, I))),
               -1);
         end if;
      end loop;
   end Check_Withs;

   --  Objects, subprograms and types inside bodies that nothing mentions but their declaration and its end
   procedure Check_Declarations (A : in out Analysis) is
      Used : Maps.Map;
      Ends : Maps.Map;
      M    : Meanings_Access;
      U    : Unit_Access;
      K    : Natural;

      function Is_Unused (R : Ref) return Boolean is
        (Sym (R).Kind in Object | Subprogram_Symbol | Type_Symbol
           and then not Sym (R).Is_Loop
           and then not Sym (R).Is_Instance
           and then not Is_Main (R)
           and then Sym (R).Scope /= 0
           and then Maps.Get (Used, Key_Of (R)) = Maps.Absent
           and then (for all T in 0 .. A.Worlds.Count - 1 => Canonical (A.Worlds.Data (T).W.all, R) = R));
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         for D in 0 .. A.Docs.Count - 1 loop
            M := A.Worlds.Data (T).Meant.Data (D);
            if M /= null then
               U := A.Docs.Data (D).U;
               for E in 0 .. U.D.Ends.Count - 1 loop
                  Maps.Set (Ends, Maps.Pair (U.Slot, U.D.Ends.Data (E).Tokens.First), 1);
               end loop;
               for I in 0 .. M.Order.Count - 1 loop
                  K := M.Order.Data (I);
                  if M.Refs.Data (K) /= (U, U.Flag.Data (K).Declared)
                       and then Maps.Get (Ends, Maps.Pair (U.Slot, K)) = Maps.Absent
                  then
                     Maps.Set (Used, Key_Of (Canonical (A.Worlds.Data (T).W.all, M.Refs.Data (K))), 1);
                  end if;
               end loop;
            end if;
         end loop;
      end loop;
      for D in 0 .. A.Docs.Count - 1 loop
         U := A.Docs.Data (D).U;
         if not Has_Errors (U) and then A.Docs.Data (D).Board = Nameless and then A.Docs.Data (D).Side = In_Body then
            for S in 0 .. U.D.Symbols.Count - 1 loop
               if Is_Unused ((U, S)) then
                  Add
                    (A,
                     D,
                     (On_Symbol (Unused, (U, S), """" & Fragments.Image (Ref'(U, S)) & """ is never used")
                      with delta Is_Warning => True),
                     -1);
               end if;
            end loop;
         end if;
      end loop;
      Maps.Clear (Used);
      Maps.Clear (Ends);
   end Check_Declarations;

   ---------------
   --  Analyse  --
   ---------------

   --  The crate of the library that has a file of this name, among those that the project's plan names; or null
   function Clashing (P : Project; D : Document) return Crate_Access is
      File : constant Name := Name_Of (File_Name (D.Unit_Name, D.Side));
   begin
      for I in 0 .. P.Loaded.Count - 1 loop
         if Is_In (Library.Data (P.Loaded.Data (I)).Files, File) then
            return Library.Data (P.Loaded.Data (I));
         end if;
      end loop;
      return null;
   end Clashing;

   --  Is a crate part of the world of target T? HALs are for one target each.
   function Is_Seen (P : Project; Wanted : Name_Lists.List; I : Natural; T : Natural; Rank : Integer) return Boolean is
      C : Crate renames Library.Data (I).all;
      N : constant String := Image (C.Name);
   begin
      return
        Has (Wanted, C.Name)
          and then (not C.Is_Loaded or else Has (P.Loaded, I))
          and then (C.Is_Loaded
                      or else N'Length < 4
                      or else N (N'Last - 3 .. N'Last) /= "_hal"
                      or else C.Name = Targets.All_Targets.Data (T).Hal)
          and then (N /= Targets.Tasking_Crate or else Rank >= Targets.Tasking_Rank);
   end Is_Seen;

   --  Nothing to report about a text with syntax errors
   procedure Note_Stumble (A : in out Analysis; Doc : Natural) is
   begin
      if not Has_Errors (A.Docs.Data (Doc).U) and then not Has (A.Stumbled, Doc) then
         Number_Lists.Append (A.Stumbled, Doc);
      end if;
   end Note_Stumble;

   function With_Dots (S : String) return String is
   begin
      return R : String := S do
         for C of R loop
            C := (if C = '_' then '.' else C);
         end loop;
      end return;
   end With_Dots;

   --  Sorts the problems by place; those at the same place stay in the order in which they were found. What follows
   --  from a syntax error is hidden behind it.
   procedure Finish (A : in out Analysis) is
      type Numbers is array (Natural range <>) of Natural;

      --  0, 1, 2 ... As the result of a function they do not lie on the stack, see Long_Texts.
      function Counted (Count : Natural) return Numbers is
      begin
         return R : Numbers (0 .. Count - 1) do
            for I in R'Range loop
               R (I) := I;
            end loop;
         end return;
      end Counted;
   begin
      for D in 0 .. A.Problems.Count - 1 loop
         declare
            Old       : Problem_Lists.List renames A.Problems.Data (D).List;
            Sorted    : Problem_Lists.List;
            Is_Broken : constant Boolean := (for some I in 0 .. Old.Count - 1 => Old.Data (I).Code = Syntax_Error);
            Order     : Numbers := Counted (Old.Count);

            function Is_Before (X, Y : Natural) return Boolean is
              (Old.Data (X).From < Old.Data (Y).From
                 or else (Old.Data (X).From = Old.Data (Y).From and then X < Y));
            procedure Sort is new Ada.Containers.Generic_Array_Sort (Natural, Natural, Numbers, Is_Before);
         begin
            Sort (Order);
            for I of Order loop
               if not Is_Broken or else Old.Data (I).Code = Syntax_Error then
                  Problem_Lists.Append (Sorted, Old.Data (I));
               end if;
            end loop;
            Problem_Lists.Free (Old);
            Old.Data := Sorted.Data;
            Old.Count := Sorted.Count;
         end;
      end loop;
   end Finish;

   --  Resolves the names of a document and turns what Worlds found into problems. Elsewhere: names of the packages
   --  that are not in this world, to their crates in the library
   procedure Resolve_Document (A : in out Analysis; Doc, World : Natural; Elsewhere : Maps.Map) is
      T : World_Of_Target renames A.Worlds.Data (World).all;
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      M : constant Meanings_Access := T.Meant.Data (Doc);

      --  Is it a part of a package that a with clause could not find? The missing unit is reported once, and not again
      --  wherever its name is used.
      function Is_Follow_Up (X : Worlds.Problem) return Boolean is
      begin
         if X.Code /= No_Member or else X.Owner.U = null or else not Sym (X.Owner).Has_Full then
            return False;
         end if;
         declare
            Full : constant Token_Range := Item_Of (X.Owner).Name;
            Lost : constant Name :=
              Lower
                ((if Is_Set (Full)
                  then Joined (X.Owner.U.Tree.Source, Full.First, Full.Last)
                  else Fragments.Image (X.Owner))
                 & "."
                 & Text_Of (U, X.From, X.Tok + 1));
         begin
            return
              (for some I in 0 .. Worlds.Problems.Count - 1 =>
                 Worlds.Problems.Data (I).Code = No_Unit
                   and then (Lower (To_String (Worlds.Problems.Data (I).Name)) = Lost
                               or else Is_Below (Lower (To_String (Worlds.Problems.Data (I).Name)), Lost)));
         end;
      end Is_Follow_Up;

      function Found (X : Worlds.Problem) return Problem is
         P    : Problem :=
           (On_Tokens
              (U, Problem_Codes'Val (Codes'Pos (X.Code) + Problem_Codes'Pos (No_Unit)), X.From, X.Tok, "")
            with delta
              Message => X.Message,
              Tok     => X.Tok,
              Name    => Name_Of (To_String (X.Name)),
              Owner   => X.Owner);
         C    : constant Integer :=
           (if X.Code = No_Unit then Maps.Get (Elsewhere, Maps.Key (Lower (To_String (X.Name)))) else Maps.Absent);
         Unit : constant String := """" & To_String (X.Name) & """";
      begin
         if X.Code = Out_Of_Range then
            Append (P.Message, " (" & Image (X.Low) & " .. " & Image (X.High) & ")");
         elsif C /= Maps.Absent then
            P.Crate := Library.Data (C).Name;
            P.Code := Other_Crate;
            P.Message :=
              To_Unbounded_String (Unit & " is in crate " & Image (P.Crate) & ", which this project does not use");
            if Image (P.Crate) = Targets.Tasking_Crate then
               P.Code := Needs_Runtime;
               P.About := Name_Of ("tasks");
               P.Message := To_Unbounded_String (Unit & " needs the light-tasking runtime");
            else
               for I in 0 .. Targets.All_Targets.Count - 1 loop
                  if Targets.All_Targets.Data (I).Hal = P.Crate then
                     P.Code := Other_Target;
                     P.Message :=
                       To_Unbounded_String (Unit & " exists only on " & Image (Targets.All_Targets.Data (I).Title));
                     exit;
                  end if;
               end loop;
            end if;
         end if;
         return P;
      end Found;
   begin
      Reset;
      Resolve (T.W.all, U);
      for K in 0 .. Refs.Count - 1 loop
         Ref_Lists.Append (M.Refs, Refs.Data (K));
      end loop;
      for I in 0 .. Order.Count - 1 loop
         Number_Lists.Append (M.Order, Order.Data (I));
      end loop;
      for K in 0 .. Known.Count - 1 loop
         Number_Lists.Append (M.Known, Known.Data (K));
      end loop;
      for I in 0 .. Unsure.Count - 1 loop
         Worlds.Token_Lists.Append (T.Unsure, Unsure.Data (I));
         Maps.Set (T.Doubts, Maps.Pair (Unsure.Data (I).U.Slot, Unsure.Data (I).K), 1);
      end loop;
      for I in 0 .. Worlds.Problems.Count - 1 loop
         if not Is_Follow_Up (Worlds.Problems.Data (I)) then
            Add (A, Doc, Found (Worlds.Problems.Data (I)), World);
         end if;
      end loop;
   exception
      when others =>
         --  One document the analysis stumbles over must not take the others down with it.
         Drop_Marks (T.W.all);
         Ref_Lists.Clear (M.Refs);
         Number_Lists.Clear (M.Order);
         Number_Lists.Clear (M.Known);
         Note_Stumble (A, Doc);
   end Resolve_Document;

   function Analyse (P : Project; Is_Full : Boolean := False) return Analysis_Access is
      A        : Analysis_Access := new Analysis;
      Selected : Number_Lists.List;
      Profile  : constant Integer := (if Is_Full then Targets.Profiles.Count - 1 else P.Profile);
      Wanted   : Name_Lists.List;

      --  The document for what concerns the whole project
      function Main_Document return Natural is
      begin
         for D in 0 .. P.Docs.Count - 1 loop
            if (P.Docs.Data (D).Board = Nameless and then P.Docs.Data (D).Unit_Name = Name_Of ("main"))
                 or else P.Docs.Data (D).Unit_Name = Lower (Image (P.Name))
            then
               return D;
            end if;
         end loop;
         return 0;
      end Main_Document;

      procedure Fill_World (Number : Natural) is
         T         : constant Target_Access := A.Worlds.Data (Number);
         Target    : constant Natural := T.Target;
         Id        : constant Name := Targets.All_Targets.Data (Target).Id;
         Rank      : constant Integer := Targets.Effective (Target, Profile);
         Elsewhere : Maps.Map;
      begin
         for D in 0 .. A.Docs.Count - 1 loop
            if A.Docs.Data (D).Board in Nameless | Id then
               Unit_Lists.Append (T.W.Units, A.Docs.Data (D).U);
               Meanings_Lists.Append (T.Meant, new Meanings_Of_Names);
            else
               Meanings_Lists.Append (T.Meant, null);
            end if;
         end loop;
         for I in 0 .. Library.Count - 1 loop
            if Is_Seen (P, Wanted, I, Target, Rank) then
               Number_Lists.Append (T.Crates, I);
            end if;
            for S in 0 .. Library.Data (I).Specs.Count - 1 loop
               if T.Crates.Count > 0 and then T.Crates.Data (T.Crates.Count - 1) = I then
                  Unit_Lists.Append (T.W.Units, Library.Data (I).Specs.Data (S));
               elsif Library.Data (I).Specs.Data (S).Name /= Nameless then
                  Maps.Set (Elsewhere, Maps.Key (Library.Data (I).Specs.Data (S).Name), I);
               end if;
            end loop;
         end loop;
         Pair (T.W.all);

         --  Crates whose sources are not here: their packages are probably called like them.
         for I in 0 .. P.Crates.Count - 1 loop
            Name_Lists.Append (T.W.Absent_Units, P.Crates.Data (I));
            if (for all C in 0 .. Library.Count - 1 =>
                  Library.Data (C).Name /= P.Crates.Data (I)
                    or else (Library.Data (C).Is_Loaded and then not Has (P.Loaded, C)))
            then
               Name_Lists.Append (T.W.Absent_Units, Name_Of (With_Dots (Image (P.Crates.Data (I)))));
            end if;
         end loop;
         for D in 0 .. A.Docs.Count - 1 loop
            if Sees (T.all, D) then
               Resolve_Document (A.all, D, Number, Elsewhere);
               Checks.Check_Runtime
                 (A.all, D, Number, (if A.Docs.Data (D).Board = Nameless then Profile else Rank));
               begin
                  Checks.Check_Bodies (A.all, D, Number);
                  Checks.Check_Duplicates (A.all, D, Number);
                  Checks.Check_Purity (A.all, D, Number);
               exception
                  when others =>
                     Note_Stumble (A.all, D);
               end;
            end if;
         end loop;
         if (for some D in 0 .. A.Docs.Count - 1 =>
               A.Docs.Data (D).Unit_Name = Name_Of ("board") and then A.Docs.Data (D).Board /= Nameless)
              and then (for all D in 0 .. A.Docs.Count - 1 =>
                          A.Docs.Data (D).Id /= Id_Of (Name_Of ("board"), In_Spec, Id)
                          or else A.Docs.Data (D).U.Tree.Source.Text'Length = 0)
         then
            Add
              (A.all,
               0,
               New_Problem
                 (No_Board,
                  0,
                  0,
                  "package Board has no variant for " & Image (Targets.All_Targets.Data (Target).Title)),
               Number);
         end if;
         for I in 0 .. P.Crates.Count - 1 loop
            declare
               Why : constant Name := Targets.Refusal (P.Crates.Data (I), Target);
            begin
               if Why /= Nameless and then P.Docs.Count > 0 then
                  Add
                    (A.all,
                     Main_Document,
                     (New_Problem
                        (Crate_Target,
                         0,
                         0,
                         "crate "
                         & Image (P.Crates.Data (I))
                         & " does not support "
                         & Image (Targets.All_Targets.Data (Target).Short)
                         & ": "
                         & Image (Why))
                      with delta Crate => P.Crates.Data (I)),
                     Number);
               end if;
            end;
         end loop;
         Maps.Clear (Elsewhere);
      end Fill_World;
   begin
      for D in 0 .. P.Docs.Count - 1 loop
         Document_Lists.Append (A.Docs, P.Docs.Data (D));
         Maps.Set (A.Doc_At, Maps.Key (P.Docs.Data (D).U.Slot), D);
         Problems_Lists.Append (A.Problems, new Problems_Of_Document);
      end loop;
      for I in 0 .. P.Selected.Count - 1 loop
         Number_Lists.Append (Selected, P.Selected.Data (I));
      end loop;
      for D in 0 .. P.Docs.Count - 1 loop
         if Is_Full
              and then P.Docs.Data (D).Board /= Nameless
              and then not Has (Selected, Targets.Find (P.Docs.Data (D).Board))
         then
            Number_Lists.Append (Selected, Targets.Find (P.Docs.Data (D).Board));
         end if;
      end loop;
      Targets.Add_Preset (Selected, Profile, Wanted);
      for I in 0 .. P.Crates.Count - 1 loop
         Name_Lists.Append (Wanted, P.Crates.Data (I));
      end loop;
      for I in 0 .. P.Loaded.Count - 1 loop
         Name_Lists.Append (Wanted, Library.Data (P.Loaded.Data (I)).Name);
      end loop;
      for I in 0 .. Selected.Count - 1 loop
         Target_World_Lists.Append
           (A.Worlds, new World_Of_Target'(Target => Selected.Data (I), W => New_World, others => <>));
      end loop;
      for D in 0 .. A.Docs.Count - 1 loop
         declare
            Source : Tokens.Source renames A.Docs.Data (D).U.Tree.Source;
         begin
            for I in 0 .. Source.Problems.Count - 1 loop
               Add_Place
                 (A.all,
                  D,
                  New_Problem
                    (Syntax_Error,
                     Source.Problems.Data (I).From,
                     Source.Problems.Data (I).To,
                     To_String (Source.Problems.Data (I).Message)));
            end loop;
         end;
      end loop;
      for D in 0 .. A.Docs.Count - 1 loop
         if not Has_Errors (A.Docs.Data (D).U) then
            Checks.Check_Kind (A.all, P, D);
         end if;
      end loop;
      for D in 0 .. A.Docs.Count - 1 loop
         declare
            C : constant Crate_Access := Clashing (P, A.Docs.Data (D));
         begin
            if C /= null then
               Add_Place
                 (A.all,
                  D,
                  On_Main
                    (A.Docs.Data (D).U,
                     Crate_Name,
                     "crate "
                     & Image (C.Name)
                     & " has a unit with this name too; "
                     & (if Is_Fixed (P, A.Docs.Data (D))
                        then "the two cannot be used together"
                        else "rename this one with F2")));
            end if;
         end;
      end loop;
      for I in 0 .. A.Worlds.Count - 1 loop
         Fill_World (I);
      end loop;
      for D in 0 .. A.Docs.Count - 1 loop
         Check_Withs (A.all, D);
      end loop;
      Check_Declarations (A.all);
      Finish (A.all);
      Number_Lists.Free (Selected);
      Name_Lists.Free (Wanted);
      return A;
   exception
      when others =>
         Free (A);
         raise;
   end Analyse;

   procedure Free (A : in out Analysis_Access) is
   begin
      if A = null then
         return;
      end if;
      for T in 0 .. A.Worlds.Count - 1 loop
         for D in 0 .. A.Worlds.Data (T).Meant.Count - 1 loop
            if A.Worlds.Data (T).Meant.Data (D) /= null then
               Ref_Lists.Free (A.Worlds.Data (T).Meant.Data (D).Refs);
               Number_Lists.Free (A.Worlds.Data (T).Meant.Data (D).Order);
               Number_Lists.Free (A.Worlds.Data (T).Meant.Data (D).Known);
               Free (A.Worlds.Data (T).Meant.Data (D));
            end if;
         end loop;
         Meanings_Lists.Free (A.Worlds.Data (T).Meant);
         Number_Lists.Free (A.Worlds.Data (T).Crates);
         Worlds.Token_Lists.Free (A.Worlds.Data (T).Unsure);
         Maps.Clear (A.Worlds.Data (T).Doubts);
         if A.Owns_Worlds then
            Free (A.Worlds.Data (T).W);
         end if;
         Free (A.Worlds.Data (T));
      end loop;
      Target_World_Lists.Free (A.Worlds);
      for D in 0 .. A.Problems.Count - 1 loop
         Problem_Lists.Free (A.Problems.Data (D).List);
         Free (A.Problems.Data (D));
      end loop;
      Problems_Lists.Free (A.Problems);
      Document_Lists.Free (A.Docs);
      Maps.Clear (A.Doc_At);
      Number_Lists.Free (A.Order);
      Number_Lists.Free (A.Stumbled);
      Free_Analysis (A);
   end Free;

   ---------------
   --  Answers  --
   ---------------

   function Find (A : Analysis; Id : Name) return Integer is
   begin
      for D in 0 .. A.Docs.Count - 1 loop
         if A.Docs.Data (D).Id = Id then
            return D;
         end if;
      end loop;
      return -1;
   end Find;

   function Doc_Of (A : Analysis; U : Unit_Access) return Integer is
      D : constant Integer := Maps.Get (A.Doc_At, Maps.Key (U.Slot));
   begin
      return (if D = Maps.Absent then -1 else D);
   end Doc_Of;

   function World_With (A : Analysis; Doc : Natural) return Target_Access is
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         if Sees (A.Worlds.Data (T).all, Doc) then
            return A.Worlds.Data (T);
         end if;
      end loop;
      raise Constraint_Error with "no target sees " & Image (A.Docs.Data (Doc).Id);
   end World_With;

   type Letters is array (Positive range <>) of Natural;

   --  Names with more bytes get no suggestion and are none: comparing two takes time and room for their product.
   Longest_Name : constant := 1_000;

   --  The characters of a text in UTF-8. The numbers need not be those of Unicode, only different ones.
   function Letters_Of (S : String) return Letters is
      R     : Letters (1 .. S'Length) := [others => 0];
      Count : Natural := 0;
   begin
      for C of S loop
         if Count > 0 and then Character'Pos (C) in 16#80# .. 16#BF# and then R (Count) < 2 ** 24 then
            R (Count) := R (Count) * 64 + Character'Pos (C) - 16#80#;
         else
            Count := Count + 1;
            R (Count) := Character'Pos (C);
         end if;
      end loop;
      return R (1 .. Count);
   end Letters_Of;

   --  How many letters have to be added, left out or changed to get from A to B
   function Distance (A, B : Letters) return Natural is
      Row    : array (0 .. B'Last) of Natural := [for J in 0 .. B'Last => J];
      Before : Natural;  --  the value left of and above the one that is worked out
      Above  : Natural;
   begin
      for I in A'Range loop
         Before := Row (0);
         Row (0) := I;
         for J in B'Range loop
            Above := Row (J);
            Row (J) := Natural'Min (Natural'Min (Above, Row (J - 1)) + 1, Before + Boolean'Pos (A (I) /= B (J)));
            Before := Above;
         end loop;
      end loop;
      return Row (B'Last);
   end Distance;

   --  The names that were visible are not kept, since there can be thousands of them; Resolve finds them again.
   function Suggestion (A : Analysis; Doc : Natural; P : Problem) return String is
      U    : constant Unit_Access := A.Docs.Data (Doc).U;
      Best : Ref;
      Least, This : Natural := Natural'Last;
   begin
      if P.Code not in No_Param | Undefined | No_Member then
         return "";
      end if;
      for T in 0 .. A.Worlds.Count - 1 loop
         if (P.On and 2 ** T) /= 0 then
            Reset;
            Resolve (A.Worlds.Data (T).W.all, U);
            for I in 0 .. Worlds.Problems.Count - 1 loop
               declare
                  X : Worlds.Problem renames Worlds.Problems.Data (I);
               begin
                  if X.Tok = P.Tok and then X.Message = P.Message then
                     if Image (Value (U, X.Tok))'Length > Longest_Name then
                        return "";
                     end if;
                     declare
                        S : constant Letters := Letters_Of (Image (Value (U, X.Tok)));
                     begin
                        for R in X.Near.First .. X.Near.Last - 1 loop
                           if Image (Sym (Found.Data (R)).Lower)'Length <= Longest_Name then
                              This := Distance (S, Letters_Of (Image (Sym (Found.Data (R)).Lower)));
                              if This < Least then
                                 Least := This;
                                 Best := Found.Data (R);
                              end if;
                           end if;
                        end loop;
                     end;
                     return
                       (if Best /= Nothing and then Least in 1 .. Natural'Max (1, Tok (U, P.Tok).Length / 3)
                        then Fragments.Image (Best)
                        else "");
                  end if;
               end;
            end loop;
            return "";
         end if;
      end loop;
      return "";
   end Suggestion;

end Projects;
