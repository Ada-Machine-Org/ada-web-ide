--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Long_Texts;
with Tokens;
use Tokens;
with Unicode_Text;

--  Contents, each section using those ahead of it: units by name; declarations and completions (Pair); outer
--  scopes; look up of a simple name; types and members; overloads; dotted names; suggestions; Resolve.
--  Look up is recursive: to know the packages in use clauses, their names have to be read as dotted names, which
--  starts again with a look up; and to know what is inherited, the names of the parent types. Use_At, the marks
--  Is_Busy, Is_Deep and Is_Followed, and Is_Collecting end that recursion.
package body Worlds is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use type Maps.Key;

   None : constant := Model.None;

   procedure Free_World is new Ada.Unchecked_Deallocation (World, World_Access);

   function Scope_At (U : Unit_Access; K : Integer) return Integer is
     (if K in 0 .. Size (U) - 1 then U.D.Scope_At.Data (K) else 0);

   --  Names to 1, or to 'Pos of a class
   Standard_Set, Predefined_Set : Maps.Map;
   --  Packages of the compiler for which it is known what their types hand down, and all names of that. Their specs are
   --  not here either, but a name that is not among these is a mistake.
   Library_Set, Inherited_Set   : Maps.Map;
   Type_Classes                 : Maps.Map;  --  of the types of package Standard

   --  What an argument and a parameter can at least be told apart by, even where the type's declaration is not here.
   --  Letters is a string, Letter a character.
   type Classes is (No_Class, Truth, Whole, Real, Letters, Letter, Enumeration, Structure);

   function Is_In (M : Maps.Map; N : Name) return Boolean is
     (N /= Nameless and then Maps.Get (M, Maps.Key (N)) /= Maps.Absent);

   function Is_Standard (N : Name) return Boolean is (Is_In (Standard_Set, N));
   function Is_Predefined (N : Name) return Boolean is (Is_In (Predefined_Set, N));

   function Class_Of (N : Name) return Classes is
     (if Is_In (Type_Classes, N) then Classes'Val (Maps.Get (Type_Classes, Maps.Key (N))) else No_Class);

   --------------------
   --  Units by name --
   --------------------

   function Unit_In (L : Unit_Lists.List; M : Maps.Map; N : Name) return Unit_Access is
      I : constant Integer := (if N = Nameless then Maps.Absent else Maps.Get (M, Maps.Key (N)));
   begin
      return (if I = Maps.Absent then null else L.Data (I));
   end Unit_In;

   function Spec (W : World; N : Name) return Unit_Access is (Unit_In (W.Specs, W.Spec_Of, N));
   function Body_Unit (W : World; N : Name) return Unit_Access is (Unit_In (W.Bodies, W.Body_Of, N));

   procedure Next (R : in out Ref) is
   begin
      R.S := Sym (R).Next;
   end Next;

   function New_World return World_Access is (new World);

   procedure Free (W : in out World_Access) is
   begin
      Unit_Lists.Free (W.Units);
      Unit_Lists.Free (W.Specs);
      Unit_Lists.Free (W.Bodies);
      Maps.Clear (W.Spec_Of);
      Maps.Clear (W.Body_Of);
      Link_Lists.Free (W.Links);
      Maps.Clear (W.Declared_At);
      Maps.Clear (W.Completed_At);
      Maps.Clear (W.Cache);
      Maps.Clear (W.Cache_In_Uses);
      Maps.Clear (W.Origins_Of);
      Maps.Clear (W.Shared);
      Maps.Clear (W.Overloaded);
      Ref_Lists.Free (W.Origins);
      Meaning_Lists.Free (W.Meanings);
      Maps.Clear (W.Withed);
      Segment_Lists.Free (W.Segments);
      Name_Lists.Free (W.Withed_Names);
      Name_Lists.Free (W.Absent_Units);
      Free_World (W);
   end Free;

   ----------------------------------
   --  Declarations and completions --
   ----------------------------------

   function Canonical (W : World; R : Ref) return Ref is
      I : constant Integer := (if Is_Symbol (R) then Maps.Get (W.Declared_At, Key_Of (R)) else Maps.Absent);
   begin
      return (if I = Maps.Absent then R else W.Links.Data (I).Declaration);
   end Canonical;

   function Completion (W : World; R : Ref) return Ref is
      I : constant Integer := (if Is_Symbol (R) then Maps.Get (W.Completed_At, Key_Of (R)) else Maps.Absent);
   begin
      return (if I = Maps.Absent then Nothing else W.Links.Data (I).Completion);
   end Completion;

   procedure Add_Link (W : in out World; Declaration, Completion : Ref; Is_Both : Boolean := False) is
   begin
      Link_Lists.Append (W.Links, (Declaration, Completion, Is_Both));
      Maps.Set (W.Declared_At, Key_Of (Completion), W.Links.Count - 1);
      if Is_Both then
         Maps.Set (W.Completed_At, Key_Of (Declaration), W.Links.Count - 1);
      end if;
   end Add_Link;

   procedure Link_Both (W : in out World; D, C : Ref) is
   begin
      Add_Link (W, D, C, Is_Both => True);
      for I in 0 .. Integer'Min (Sym (D).Parameters, Sym (C).Parameters) - 1 loop
         if Sym (Parameter_Of (D, I)).Lower = Sym (Parameter_Of (C, I)).Lower then
            Add_Link (W, Parameter_Of (D, I), Parameter_Of (C, I));
         end if;
      end loop;
   end Link_Both;

   --  Are two subtype marks the same, whatever they are selected from? The spec may say Machine.Pin where the body has
   --  a use clause and says Pin. Compares token by token; Skip passes over the prefixes.
   function Same_Mark (X, Y : Ref) return Boolean is
      A : Token_Range := Sym (X).Subtype_Mark;
      B : Token_Range := Sym (Y).Subtype_Mark;

      procedure Skip (U : Unit_Access; R : in out Token_Range) is
      begin
         while R.First < R.Last
                 and then (V (U, R.First) = Dot or else (R.First + 1 < R.Last and then V (U, R.First + 1) = Dot))
         loop
            R.First := R.First + 1;
         end loop;
      end Skip;
   begin
      loop
         Skip (X.U, A);
         Skip (Y.U, B);
         if A.First >= A.Last or else B.First >= B.Last then
            return A.First >= A.Last and then B.First >= B.Last;
         elsif Value (X.U, A.First) /= Value (Y.U, B.First) then
            return False;
         end if;
         A.First := A.First + 1;
         B.First := B.First + 1;
      end loop;
   end Same_Mark;

   function Has_Same_Types (X, Y : Ref) return Boolean is
     ((for all I in 0 .. Sym (X).Parameters - 1 => Same_Mark (Parameter_Of (X, I), Parameter_Of (Y, I)))
        and then Same_Mark (X, Y));

   function Has_Same_Names (X, Y : Ref) return Boolean is
     (Sym (X).Is_Function = Sym (Y).Is_Function
        and then Sym (X).Has_Profile = Sym (Y).Has_Profile
        and then Sym (X).Parameters = Sym (Y).Parameters
        and then (for all I in 0 .. Sym (X).Parameters - 1 =>
                    Sym (Parameter_Of (X, I)).Lower = Sym (Parameter_Of (Y, I)).Lower));


   --  A private or incomplete type and its full declaration are one type; so are
   --  deferred constants. The members that both views have, which are discriminants, are linked too.
   --  Goes on into nested packages.
   procedure Pair_Views (W : in out World; U : Unit_Access; Scope : Integer) is
      P    : Ref := (U, First_In (U, Scope));
      F, M : Ref;
      Q    : Integer;

      function Has_Private (R : Token_Range) return Boolean is
        (for some K in R.First .. R.Last - 1 => V (U, K) = K_Private);
   begin
      while P.S /= None loop
         if Sym (P).Is_First then
            F := (U, Sym (P).Next_Same);
            while F.S /= None loop
               if Is_Kind (P, Type_Symbol)
                    and then Is_Kind (F, Type_Symbol)
                    and then Completion (W, P) = Nothing
                    and then (not Is_Set (Sym (P).Definition) or else Has_Private (Sym (P).Definition))
               then
                  Link_Both (W, P, F);
                  M := (U, First_In (U, Members_Of (F)));
                  while M.S /= None loop
                     Q := First_Of (U, Members_Of (P), Sym (M).Lower);
                     if Q /= None then
                        Add_Link (W, (U, Q), M);
                     end if;
                     Next (M);
                  end loop;
               elsif Is_Kind (P, Object)
                       and then Is_Kind (F, Object)
                       and then Sym (P).Is_Constant
                       and then not Is_Set (Sym (P).Init)
                       and then Is_Set (Sym (F).Init)
                       and then Completion (W, P) = Nothing
               then
                  Link_Both (W, P, F);
               end if;
               F.S := Sym (F).Next_Same;
            end loop;
         end if;
         Next (P);
      end loop;
      P := (U, First_In (U, Scope));
      while P.S /= None loop
         if Is_Kind (P, Package_Symbol) and then Members_Of (P) /= None then
            Pair_Views (W, U, Members_Of (P));
         end if;
         Next (P);
      end loop;
   end Pair_Views;

   --  Overloads belong to the body with the same types; names alone decide only where
   --  that leaves no choice. Hence two rounds: first by types, then by the names of the parameters alone for what is
   --  still without a partner, and there only if exactly one declaration is left.
   --  The declaration can be in the spec or in the body itself. Spec_Scope is None for a body without a spec.
   --  An incomplete type of the spec that the body completes is linked as well.
   --  Then the same for all bodies inside: that of a package or protected unit together with its declaration, any other
   --  body by itself. Packages without a body here are gone through too.
   procedure Pair_Scopes
     (W : in out World; Spec_Unit : Unit_Access; Spec_Scope : Integer; Body_Unit : Unit_Access; Body_Scope : Integer)
   is
      C, D  : Ref;
      First : Ref;
      Count : Natural;

      function Is_Body (R : Ref) return Boolean is
        (Sym (R).Side = In_Body or else (Sym (R).Side = In_Spec and then Sym (R).Is_Complete));  --  is null, is (...)

      procedure Consider (U : Unit_Access; Scope : Integer; By_Type : Boolean) is
         X : Ref := (U, (if Scope = None then None else First_Of (U, Scope, Sym (C).Lower)));
      begin
         while X.S /= None loop
            if X /= C
                 and then not Sym (X).Is_Complete
                 and then not Sym (X).Is_Abstract
                 and then Sym (X).Side = In_Spec
                 and then Sym (X).Kind = Sym (C).Kind
                 and then Completion (W, X) = Nothing
                 and then (Sym (C).Kind /= Subprogram_Symbol
                             or else (Has_Same_Names (X, C) and then (not By_Type or else Has_Same_Types (X, C))))
            then
               Count := Count + 1;
               if Count = 1 then
                  First := X;
               end if;
            end if;
            X.S := Sym (X).Next_Same;
         end loop;
      end Consider;
   begin
      if Body_Scope = None then
         return;
      end if;
      for By_Type in reverse Boolean loop
         C := (Body_Unit, First_In (Body_Unit, Body_Scope));
         while C.S /= None loop
            if By_Type and then Sym (C).Kind = Type_Symbol and then Spec_Scope /= None then
               D := (Spec_Unit, First_Of (Spec_Unit, Spec_Scope, Sym (C).Lower));
               if D.S /= None
                    and then Sym (D).Kind = Type_Symbol
                    and then not Is_Set (Sym (D).Definition)
                    and then Completion (W, D) = Nothing
               then
                  Link_Both (W, D, C);
               end if;
            end if;
            if Is_Body (C) and then Maps.Get (W.Declared_At, Key_Of (C)) = Maps.Absent then
               Count := 0;
               Consider (Spec_Unit, Spec_Scope, By_Type);
               Consider (Body_Unit, Body_Scope, By_Type);
               if Count = 1 or else (Count > 1 and then By_Type) then
                  Link_Both (W, First, C);
               end if;
            end if;
            Next (C);
         end loop;
      end loop;
      C := (Body_Unit, First_In (Body_Unit, Body_Scope));
      while C.S /= None loop
         if Is_Body (C) then
            if Sym (C).Kind in Package_Symbol | Protected_Symbol then
               D := Canonical (W, C);
               if Maps.Get (W.Declared_At, Key_Of (C)) = Maps.Absent then
                  Pair_Scopes (W, null, None, Body_Unit, Members_Of (C));
               else
                  Pair_Scopes (W, D.U, Members_Of (D), Body_Unit, Members_Of (C));
               end if;
            else
               Pair_Scopes (W, null, None, Body_Unit, Sym (C).Inside);
            end if;
         elsif Sym (C).Kind = Package_Symbol then  --  its private part can hold expression functions
            Pair_Scopes (W, null, None, Body_Unit, Members_Of (C));
         end if;
         Next (C);
      end loop;
   end Pair_Scopes;

   --  The views come first because Pair_Scopes asks what has a completion already. After the bodies that have a spec
   --  unit come those that none leads to: inside a library procedure or a spec, then in blocks. Accept statements are
   --  last, because the body of their task has to be linked with its declaration, and both can be in a block.
   procedure Pair (W : in out World) is
      procedure Add (L : in out Unit_Lists.List; M : in out Maps.Map; U : Unit_Access) is
      begin
         if not Is_In (M, U.Name) then
            Unit_Lists.Append (L, U);
            Maps.Set (M, Maps.Key (U.Name), L.Count - 1);
         end if;
      end Add;

      --  Parameters of an accept statement stand for those of the entry. Scope is that of the statement; the first
      --  scope around it with an owner has to be the task body. If entries are overloaded, the first one counts whose
      --  parameters have the same names in the same order. Types are not compared.
      procedure Link_Accept (U : Unit_Access; Scope : Integer) is
         S       : Integer := U.D.Scopes.Data (Scope).Parent;
         A, E, P : Ref;
         Same    : Boolean;
      begin
         while S /= None and then U.D.Scopes.Data (S).Owner = None loop
            S := U.D.Scopes.Data (S).Parent;
         end loop;
         if S = None or else not Is_Kind ((U, U.D.Scopes.Data (S).Owner), Task_Symbol) then
            return;
         end if;
         A := Canonical (W, (U, U.D.Scopes.Data (S).Owner));
         E := (A.U, First_Of (A.U, Members_Of (A), Value (U, U.D.Scopes.Data (Scope).A + 1)));
         while E.S /= None loop
            P := (U, First_In (U, Scope));
            Same := True;
            for I in 0 .. Sym (E).Parameters - 1 loop
               Same := P.S /= None and then Is_Kind (P, Parameter) and then Sym (P).Lower = Sym (Parameter_Of (E, I)).Lower;
               exit when not Same;
               Next (P);
            end loop;
            if Same and then Is_Kind (E, Subprogram_Symbol) and then (P.S = None or else not Is_Kind (P, Parameter)) then
               P := (U, First_In (U, Scope));
               for I in 0 .. Sym (E).Parameters - 1 loop
                  Add_Link (W, Parameter_Of (E, I), P);
                  Next (P);
               end loop;
               return;
            end if;
            E.S := Sym (E).Next_Same;
         end loop;
      end Link_Accept;

      --  Fills Shared
      procedure Find_Shared is
         Literals : Maps.Map;
         U        : Unit_Access;
      begin
         for Is_Function in Boolean loop  --  first the literals
            for I in 0 .. W.Units.Count - 1 loop
               U := W.Units.Data (I);
               for S in 0 .. U.D.Symbols.Count - 1 loop
                  if (if Is_Function
                      then U.D.Symbols.Data (S).Is_Function
                      else U.D.Symbols.Data (S).Kind = Literal)
                  then
                     if Is_In (Literals, U.D.Symbols.Data (S).Lower) then
                        Maps.Set (W.Shared, Maps.Key (U.D.Symbols.Data (S).Lower), 1);
                     elsif not Is_Function and then U.D.Symbols.Data (S).Lower /= Nameless then
                        Maps.Set (Literals, Maps.Key (U.D.Symbols.Data (S).Lower), 1);
                     end if;
                  end if;
               end loop;
            end loop;
         end loop;
         Maps.Clear (Literals);
      end Find_Shared;

      --  Fills Overloaded. Needs the links, because a body is no other subprogram than its declaration.
      procedure Find_Overloaded is
         type Two_Kinds is array (1 .. 2) of Symbol_Kinds;
         Seen : Maps.Map;
         R    : Ref;
      begin
         for K of Two_Kinds'(Literal, Subprogram_Symbol) loop  --  first the literals
            for I in 0 .. W.Units.Count - 1 loop
               for S in 0 .. W.Units.Data (I).D.Symbols.Count - 1 loop
                  R := (W.Units.Data (I), S);
                  if Sym (R).Kind = K and then Sym (R).Lower /= Nameless and then Canonical (W, R) = R then
                     if K = Subprogram_Symbol and then Is_In (Seen, Sym (R).Lower) then
                        Maps.Set (W.Overloaded, Maps.Key (Sym (R).Lower), 1);
                     else
                        Maps.Set (Seen, Maps.Key (Sym (R).Lower), 1);
                     end if;
                  end if;
               end loop;
            end loop;
         end loop;
         Maps.Clear (Seen);
      end Find_Overloaded;

      U, S : Unit_Access;
   begin
      Find_Shared;
      for I in 0 .. W.Units.Count - 1 loop
         U := W.Units.Data (I);
         if U.Name /= Nameless then
            if (U.Is_Body and then Is_Kind (Main (U), Package_Symbol))
                 or else (Sym (Main (U)).Side = In_Body and then Is_In (W.Spec_Of, U.Name))
            then
               Add (W.Bodies, W.Body_Of, U);
            else
               Add (W.Specs, W.Spec_Of, U);
            end if;
         end if;
      end loop;
      for I in 0 .. W.Specs.Count + W.Bodies.Count - 1 loop
         U := (if I < W.Specs.Count then W.Specs.Data (I) else W.Bodies.Data (I - W.Specs.Count));
         for Scope in 1 .. U.D.Scopes.Count - 1 loop  --  Pair_Views itself goes into nested packages
            if U.D.Scopes.Data (Scope).Owner in None | U.D.Main
                 or else Sym ((U, U.D.Scopes.Data (Scope).Owner)).Kind /= Package_Symbol
            then
               Pair_Views (W, U, Scope);
            end if;
         end loop;
      end loop;
      for I in 0 .. W.Bodies.Count - 1 loop
         U := W.Bodies.Data (I);
         S := Spec (W, U.Name);
         if S /= null then
            Link_Both (W, Main (S), Main (U));
            if Members_Of (Main (S)) /= None and then Members_Of (Main (U)) /= None then
               Pair_Scopes (W, S, Members_Of (Main (S)), U, Members_Of (Main (U)));
            end if;
         end if;
      end loop;
      for I in 0 .. W.Specs.Count - 1 loop
         U := W.Specs.Data (I);
         if Is_Kind (Main (U), Subprogram_Symbol) and then Sym (Main (U)).Inside /= None then
            Pair_Scopes (W, null, None, U, Sym (Main (U)).Inside);
         else
            Pair_Scopes (W, null, None, U, Members_Of (Main (U)));
         end if;
      end loop;
      for Is_Accept in Boolean loop  --  first what blocks declare
         for I in 0 .. W.Specs.Count + W.Bodies.Count - 1 loop
            U := (if I < W.Specs.Count then W.Specs.Data (I) else W.Bodies.Data (I - W.Specs.Count));
            for Scope in 1 .. U.D.Scopes.Count - 1 loop
               if U.D.Scopes.Data (Scope).Owner /= None then
                  null;
               elsif Is_Accept and then V (U, U.D.Scopes.Data (Scope).A) = K_Accept then
                  Link_Accept (U, Scope);
               elsif not Is_Accept then
                  Pair_Scopes (W, null, None, U, Scope);
               end if;
            end loop;
         end loop;
      end loop;
      Find_Overloaded;
   end Pair;

   ------------------
   --  Outer scopes --
   ------------------

   type Scope_Ref is record
      U : Unit_Access;
      S : Integer := None;
   end record;
   Nowhere : constant Scope_Ref := (null, None);
   package Scope_Lists is new Growing (Scope_Ref);
   Chains : Scope_Lists.List;  --  used like a stack: a segment for each chain that is being walked

   function Scope_Of (R : Scope_Ref) return Scope is (R.U.D.Scopes.Data (R.S)) with Inline;
   function Owner_Of (R : Scope_Ref) return Ref is
     (if Scope_Of (R).Owner = None then Nothing else (R.U, Scope_Of (R).Owner));

   --  The enclosing scope, continuing into the spec and parent units
   --  Within a unit it is Parent, except for scope 0, which holds only the context clauses: Look_Up_New searches it by
   --  itself. From the root of a unit, or from the formals around it, the way leads from a body to its spec and from
   --  there to the spec of the parent unit. Nowhere is the end.
   function Outer (W : World; R : Scope_Ref) return Scope_Ref is
      S         : constant Scope := Scope_Of (R);
      Spec_Unit : Unit_Access;
   begin
      if S.Parent /= None and then not S.Is_Around and then (S.Owner = None or else S.Parent /= 0) then
         return (R.U, S.Parent);
      elsif not S.Is_Around and then (S.Owner = None or else R.S /= R.U.D.Root) then
         return Nowhere;
      end if;
      Spec_Unit := Spec (W, R.U.Name);
      if S.Is_Around or else Body_Unit (W, R.U.Name) /= R.U or else Spec_Unit = null or else Spec_Unit = R.U then
         Spec_Unit := Spec (W, Parent (R.U.Name));
      end if;
      return (if Spec_Unit = null then Nowhere else (Spec_Unit, Spec_Unit.D.Root));
   end Outer;

   --  Appends From and all scopes around it to Chains, the innermost first. Is_Seen ends the way where texts contradict
   --  each other and lead back. The caller sets Chains.Count back when it is done; that holds for all lists here that
   --  are used like a stack, since a search can start others.
   procedure Append_Chain (W : World; From : Scope_Ref) is
      Start        : constant Natural := Chains.Count;
      At_Scope, Up : Scope_Ref := From;
      Owner, D     : Ref;

      function Is_Seen (R : Scope_Ref) return Boolean is
        (for some I in Start .. Chains.Count - 1 => Chains.Data (I) = R);

      procedure Add (U : Unit_Access; Scope : Integer) is
      begin
         if Scope /= None and then not Is_Seen ((U, Scope)) then
            Scope_Lists.Append (Chains, (U, Scope));
         end if;
      end Add;
   begin
      while At_Scope.S /= None and then not Is_Seen (At_Scope) loop
         Scope_Lists.Append (Chains, At_Scope);
         Owner := Owner_Of (At_Scope);

         --  A protected, task or nested package body sees its own declaration's private
         --  parts.
         if Is_Symbol (Owner)
              and then not Is_Main (Owner)
              and then Maps.Get (W.Declared_At, Key_Of (Owner)) /= Maps.Absent
         then
            D := Canonical (W, Owner);
            Add (D.U, Members_Of (D));
            Add (D.U, Sym (D).Formals);
         end if;
         Up := Outer (W, At_Scope);
         if Up.S = None
              and then Is_Symbol (Owner)
              and then Sym (Main (Owner.U)).Formals /= None
              and then At_Scope.S = Owner.U.D.Root
         then
            Add (Owner.U, Sym (Main (Owner.U)).Formals);
         end if;
         At_Scope := Up;
      end loop;
   end Append_Chain;

   -------------
   --  Look up --
   -------------

   function Base_Type (W : in out World; R : Ref; Depth : Natural := 0) return Ref;
   function Member (W : in out World; R : Ref; N : Name; With_Inherited : Boolean := True) return Meanings;
   function Derived_At (T : Ref) return Integer;
   function Parent_Type (W : in out World; T : Ref) return Ref;
   function Is_From_Library (W : in out World; T : Ref) return Boolean;

   Lineage : Ref_Lists.List;  --  of types; used like a stack
   procedure Append_Lineage (W : in out World; R : Ref);

   Undeclared : constant Meanings := (Nothing, False);
   type Two_Refs is array (1 .. 2) of Ref;

   function One (R : Ref) return Meanings is ((R, False));
   function All_Of (U : Unit_Access; S : Integer) return Meanings is (if S = None then Undeclared else ((U, S), True));
   function Is_Declared (M : Meanings) return Boolean is (M.First /= Nothing);

   function Declared_In (U : Unit_Access; Scope : Integer; N : Name) return Meanings is
     (All_Of (U, First_Of (U, Scope, N)));

   Packages : Ref_Lists.List;  --  used like a stack

   --  Does the clause at token K of its unit count for a name of U? A name in a use clause (Use_At) sees only the
   --  clauses ahead of that, so that none waits for itself.
   function Is_Ahead (Uses_Unit : Unit_Access; K : Integer; U : Unit_Access; Use_At : Integer) return Boolean is
     (Use_At = None or else Uses_Unit /= U or else K < Use_At);

   --  The packages that use clauses open up in Scope, or the types of `use all type`: appended to Packages, those of
   --  inner scopes first. `use type` is left out, as it opens up only operators.
   --  A name in a use clause can stand for others, such as the one behind `renames`. These are looked up through all
   --  use clauses. Is_Busy takes the clause out of that search, else it would not end. What is looked up meanwhile goes
   --  to the cache as well, although it was found without the clause.
   procedure Append_Used
     (W : in out World; Scope : Scope_Ref; U : Unit_Access; Use_At : Integer := None; Of_Types : Boolean := False)
   is
      Start : constant Natural := Chains.Count;

      procedure Take (Uses_Unit : Unit_Access; Uses_Scope : Integer) is
         I : Integer := Uses_Unit.D.Scopes.Data (Uses_Scope).First_Use;
         C : Token_Range;
         R : Ref;
      begin
         while I /= None loop
            C := Uses_Unit.D.Uses.Data (I).Tokens;
            I := Uses_Unit.D.Uses.Data (I).Next;
            if V (Uses_Unit, C.First + 1) /= K_Type
                 and then (V (Uses_Unit, C.First + 1) = K_All) = Of_Types
                 and then Is_Ahead (Uses_Unit, C.First, U, Use_At)
                 and then not Uses_Unit.Flag.Data (C.First).Is_Busy
            then
               --  Names in use clauses must not resolve through themselves
               Uses_Unit.Flag.Data (C.First).Is_Busy := True;
               for K in C.First + 1 .. C.Last - 1 loop
                  if Kind (Uses_Unit, K) = Identifier and then V (Uses_Unit, K - 1) /= Dot then
                     R := Name_At (W, Uses_Unit, K).Last;
                     if Is_Kind (R, (if Of_Types then Type_Symbol else Package_Symbol)) then
                        Ref_Lists.Append (Packages, R);
                     end if;
                  end if;
               end loop;
               Uses_Unit.Flag.Data (C.First).Is_Busy := False;
            end if;
         end loop;
      end Take;

      S : Scope_Ref;
   begin
      Append_Chain (W, Scope);
      for I in Start .. Chains.Count - 1 loop
         S := Chains.Data (I);
         Take (S.U, S.S);
         if Scope_Of (S).Owner /= None and then S.S = S.U.D.Root then
            Take (S.U, 0);
         end if;
      end loop;
      Take (U, 0);
      Chains.Count := Start;
   end Append_Used;

   --  Do the tokens First .. Last - 1 name a package in Library_Set?
   function Is_Of_Library (U : Unit_Access; First, Last : Integer) return Boolean is
     (Last > First and then Is_In (Library_Set, Name_Of (Unicode_Text.Lower (Joined (U.Tree.Source, First, Last)))));

   --  Does a use clause name a package, or a type for `use all type`, whose spec is not here? Walks through the same
   --  clauses as Append_Used. Is_Busy marks the names here, not the whole clause.
   --  With Is_Other, only packages count that are not in Library_Set. A name that is marked may be one, so it counts.
   function Uses_Opaque
     (W : in out World; Scope : Scope_Ref; U : Unit_Access; Use_At : Integer; Is_Other : Boolean := False) return Boolean
   is
      Start : constant Natural := Chains.Count;
      Of_U  : Unit_Access renames U;

      function Has (U : Unit_Access; Scope : Integer) return Boolean is
         I : Integer := U.D.Scopes.Data (Scope).First_Use;
         C : Token_Range;
         R : Name_End;
      begin
         while I /= None loop
            C := U.D.Uses.Data (I).Tokens;
            I := U.D.Uses.Data (I).Next;
            if V (U, C.First + 1) /= K_Type and then Is_Ahead (U, C.First, Of_U, Use_At) then
               for K in C.First + 1 .. C.Last - 1 loop
                  if Kind (U, K) = Identifier and then V (U, K - 1) /= Dot then
                     if not U.Flag.Data (K).Is_Busy then
                        U.Flag.Data (K).Is_Busy := True;
                        R := Name_At (W, U, K);
                        U.Flag.Data (K).Is_Busy := False;
                        if Is_Opaque (R.Last) and then not (Is_Other and then Is_Of_Library (U, K, R.Tok + 1)) then
                           return True;
                        end if;
                     elsif Is_Other then
                        return True;
                     end if;
                  end if;
               end loop;
            end if;
         end loop;
         return False;
      end Has;

      S     : Scope_Ref;
      Found : Boolean := False;
   begin
      Append_Chain (W, Scope);
      for I in Start .. Chains.Count - 1 loop
         S := Chains.Data (I);
         Found := Has (S.U, S.S) or else (Scope_Of (S).Owner /= None and then S.S = S.U.D.Root and then Has (S.U, 0));
         exit when Found;
      end loop;
      Chains.Count := Start;
      return Found or else Has (U, 0);
   end Uses_Opaque;

   function Withed (W : in out World; U : Unit_Access) return Segment is
      Known : constant Integer := Maps.Get (W.Withed, Maps.Key (U.Slot));
      Start : constant Natural := W.Withed_Names.Count;

      procedure Add (N : Name) is
      begin
         if (for all I in Start .. W.Withed_Names.Count - 1 => W.Withed_Names.Data (I) /= N) then
            Name_Lists.Append (W.Withed_Names, N);
         end if;
      end Add;

      procedure Add_Withs (U : Unit_Access) is
         R : Token_Range;
      begin
         for I in 0 .. U.D.Withs.Count - 1 loop
            R := U.D.Withs.Data (I).Tokens;
            Add (Name_Of (Unicode_Text.Lower (Joined (U.Tree.Source, R.First, R.Last))));
         end loop;
      end Add_Withs;

      S : Unit_Access := Spec (W, U.Name);
      P : Name := Parent (U.Name);
   begin
      if Known /= Maps.Absent then
         return W.Segments.Data (Known);
      end if;
      Add_Withs (U);
      if S /= null and then S /= U then
         Add_Withs (S);
      end if;
      while P /= Nameless loop
         S := Spec (W, P);
         if S /= null then
            Add_Withs (S);
         end if;
         Add (P);
         P := Parent (P);
      end loop;
      Segment_Lists.Append (W.Segments, (Start, W.Withed_Names.Count));
      Maps.Set (W.Withed, Maps.Key (U.Slot), W.Segments.Count - 1);
      return (Start, W.Withed_Names.Count);
   end Withed;

   --  Is N, or a unit below it, named by a with clause?
   function Is_Withed (W : in out World; U : Unit_Access; N : Name) return Boolean is
      R : constant Segment := Withed (W, U);
   begin
      return
        (for some I in R.First .. R.Last - 1 =>
           W.Withed_Names.Data (I) = N or else Is_Below (W.Withed_Names.Data (I), N));
   end Is_Withed;

   Is_Collecting : Boolean := False;  --  origins; a name of a type is never inherited, so none is asked for meanwhile

   --  The types that hand something down to those derived in scope S, or to type S: each of these itself, then the
   --  types it is made from, step by step. That a type counts as its own origin does no harm in a scope, where its
   --  operations were looked for before, and makes `use all type` find them.
   --  An opaque one stands for a type whose operations are not known; it comes last. Opaque_Guessed can hand down any
   --  name, Opaque is from a package in Library_Set and hands down only those in Inherited_Set.
   --  The answer is a segment of W.Origins. While types are collected here, Lineage holds them, and each only once.
   function Origins (W : in out World; U : Unit_Access; S : Integer; Is_Type : Boolean) return Segment is
      Key                 : constant Maps.Key :=
        Maps.Key (U.Slot) * 2**48 + Maps.Key (S + 1) * 2 + Maps.Key (Boolean'Pos (Is_Type));
      Known               : constant Integer := Maps.Get (W.Origins_Of, Key);
      First               : constant Natural := Lineage.Count;
      Start               : constant Natural := W.Origins.Count;
      Is_Open, Is_Library : Boolean := False;
      T                   : Ref;

      procedure Collect (Of_Type : Ref) is
         A : Ref := Of_Type;
         P : Ref;
      begin
         loop
            if Is_Kind (Completion (W, A), Type_Symbol) then
               A := Completion (W, A);
            end if;
            exit when (for some I in First .. Lineage.Count - 1 => Lineage.Data (I) = A);
            Ref_Lists.Append (Lineage, A);
            P := Parent_Type (W, A);
            if Is_Opaque (P) and then P /= Opaque_Standard then
               if Is_From_Library (W, A) then
                  Is_Library := True;
               else
                  Is_Open := True;
               end if;
            end if;
            exit when not Is_Kind (P, Type_Symbol);
            A := P;
         end loop;
      end Collect;
   begin
      if Known /= Maps.Absent then
         return W.Segments.Data (Known);
      elsif S = None or else Is_Collecting then
         return (0, 0);
      end if;
      Is_Collecting := True;
      if Is_Type then
         Collect ((U, S));
      else
         T := (U, First_In (U, S));
         while T.S /= None loop
            if Is_Kind (T, Type_Symbol) and then not Sym (T).Is_Subtype and then Derived_At (T) /= None then
               Collect (T);
            end if;
            Next (T);
         end loop;
      end if;
      Is_Collecting := False;
      for I in First .. Lineage.Count - 1 loop
         Ref_Lists.Append (W.Origins, Lineage.Data (I));
      end loop;
      Lineage.Count := First;
      if Is_Open or else Is_Library then
         Ref_Lists.Append (W.Origins, (if Is_Open then Opaque_Guessed else Opaque));
      end if;
      Segment_Lists.Append (W.Segments, (Start, W.Origins.Count));
      Maps.Set (W.Origins_Of, Key, W.Segments.Count - 1);
      return (Start, W.Origins.Count);
   end Origins;

   --  Is one of the meanings a literal of T or a subprogram with a parameter or a result of T? Others are not handed
   --  down.
   function Belongs (W : in out World; M : Meanings; T : Ref) return Boolean is
      R : Ref := M.First;

      --  Is X of T or of a subtype of T?
      function Is_Of_T (X : Ref) return Boolean is
         First : constant Natural := Lineage.Count;
         Found : Boolean := False;
      begin
         Append_Lineage (W, Type_Of (W, X));
         for I in First .. Lineage.Count - 1 loop
            Found := Lineage.Data (I) = T;
            exit when Found or else not Sym (Lineage.Data (I)).Is_Subtype;
         end loop;
         Lineage.Count := First;
         return Found;
      end Is_Of_T;
   begin
      while R.S /= None loop
         if (Sym (R).Kind = Literal and then Sym (R).Of_Type = T.S)
              or else (Sym (R).Kind = Subprogram_Symbol
                         and then (not Sym (R).Has_Profile
                                     or else Is_Of_T (R)
                                     or else (for some I in 0 .. Sym (R).Parameters - 1 =>
                                                Is_Of_T (Parameter_Of (R, I)))))
         then
            return True;
         end if;
         R.S := Sym (R).Next_Same;
      end loop;
      return False;
   end Belongs;

   --  What types have from those they are derived from: literals and subprograms. No declaration of these stands where
   --  the derived type is, so the answer is that of the parent type. S is a scope or a type, as for Origins.
   function Inherited
     (W : in out World; U : Unit_Access; S : Integer; N : Name; Is_Type : Boolean := False) return Meanings
   is
      From : constant Segment := Origins (W, U, S, Is_Type);
      A    : Ref;
      R    : Meanings;
   begin
      for I in From.First .. From.Last - 1 loop
         A := W.Origins.Data (I);
         if Is_Symbol (A) then
            R := Declared_In (A.U, Sym (A).Scope, N);
            if Is_Declared (R) and then Belongs (W, R, A) then
               return R;
            end if;
         elsif A = Opaque_Guessed or else Is_In (Inherited_Set, N) then
            return One (Opaque_Guessed);
         end if;
      end loop;
      return Undeclared;
   end Inherited;

   --  The same for a name that nothing declares outright: in the scopes from Scope outwards, then in the types and
   --  packages of use clauses
   function Look_Up_Inherited
     (W : in out World; N : Name; Scope : Scope_Ref; U : Unit_Access; Use_At : Integer) return Meanings
   is
      Start : constant Natural := Chains.Count;
      First : constant Natural := Packages.Count;
      R     : Meanings := Undeclared;
      P     : Ref;
   begin
      Append_Chain (W, Scope);
      for I in Start .. Chains.Count - 1 loop
         R := Inherited (W, Chains.Data (I).U, Chains.Data (I).S, N);
         exit when Is_Declared (R);
      end loop;
      Chains.Count := Start;
      if not Is_Declared (R) then
         Append_Used (W, Scope, U, Use_At, Of_Types => True);
         Append_Used (W, Scope, U, Use_At);
         for I in First .. Packages.Count - 1 loop
            P := Packages.Data (I);
            if Is_Kind (P, Type_Symbol) then
               R := Inherited (W, P.U, P.S, N, Is_Type => True);
            else
               P := Follow (W, P);
               R := (if Is_Kind (P, Package_Symbol) then Inherited (W, P.U, Members_Of (P), N) else Undeclared);
            end if;
            exit when Is_Declared (R);
         end loop;
         Packages.Count := First;
      end if;
      return R;
   end Look_Up_Inherited;

   --  Look_Up without the cache
   function Look_Up_New
     (W : in out World; N : Name; Scope : Scope_Ref; U : Unit_Access; Use_At : Integer) return Meanings
   is
      Start : constant Natural := Chains.Count;
      First : constant Natural := Packages.Count;
      S     : Scope_Ref;
      R     : Meanings := Undeclared;
      P     : Unit_Access;
      Above : Name;
   begin
      Append_Chain (W, Scope);
      for I in Start .. Chains.Count - 1 loop
         S := Chains.Data (I);
         R := Declared_In (S.U, S.S, N);
         if not Is_Declared (R) and then Scope_Of (S).Owner /= None and then Sym (Owner_Of (S)).Lower = N then
            R := One (Owner_Of (S));  --  the unit itself
         end if;
         exit when Is_Declared (R);
      end loop;
      Chains.Count := Start;
      if not Is_Declared (R) then
         R := Declared_In (U, 0, N);
      end if;
      if Is_Declared (R) then
         return R;
      end if;

      --  Units are visible outright and hide what a use clause opens up.
      P := Spec (W, N);
      if Is_Withed (W, U, N) then
         return One (if P = null then Opaque else Main (P));
      elsif P /= null and then (U.Name = N or else Is_Below (U.Name, N)) then
         return One (Main (P));
      end if;

      --  `with A.D` makes D visible in A and below it.
      Above := U.Name;
      while Above /= Nameless loop
         if Is_Withed (W, U, Child (Above, N)) then
            P := Spec (W, Child (Above, N));
            return One (if P = null then Opaque else Main (P));
         end if;
         Above := Parent (Above);
      end loop;
      Append_Used (W, Scope, U, Use_At);
      for I in First .. Packages.Count - 1 loop
         R := Member (W, Packages.Data (I), N, With_Inherited => False);
         exit when Is_Declared (R);
      end loop;
      Packages.Count := First;
      if Is_Declared (R) then
         return R;
      end if;
      if Is_In (Standard_Set, N) then
         return One (Opaque_Standard);
      end if;
      R := Look_Up_Inherited (W, N, Scope, U, Use_At);
      if Is_Declared (R) then
         return R;
      end if;

      --  Names from a used package whose spec is not here cannot be called undefined.
      return (if Uses_Opaque (W, Scope, U, Use_At) then One (Opaque_Guessed) else Undeclared);
   end Look_Up_New;

   function Look_Up
     (W : in out World; N : Name; Scope : Integer; Scope_Unit, U : Unit_Access; Use_At : Integer := Model.None)
      return Meanings
   is
      --  16 bits for the slot, 24 for the scope or the token, 24 for the name
      Key   : constant Maps.Key :=
        Maps.Key (Scope_Unit.Slot) * 2**48
          + Maps.Key (if Use_At = None then Scope else Use_At) * 2**24
          + Maps.Key (N);
      Known : constant Integer := Maps.Get ((if Use_At = None then W.Cache else W.Cache_In_Uses), Key);
      Again : Integer;
      R     : Meanings;
   begin
      if Known /= Maps.Absent then
         return W.Meanings.Data (Known);
      end if;
      R := Look_Up_New (W, N, (Scope_Unit, Scope), U, Use_At);

      --  `package P renames N; use P;` asks for N again, to know what P opens up. If N is not declared, P is opaque,
      --  and N could come from it. The inner answer, for which P was not followed again, says that N is undeclared.
      Again := Maps.Get ((if Use_At = None then W.Cache else W.Cache_In_Uses), Key);
      if (R.First = Opaque or else R.First = Opaque_Guessed)
           and then Again /= Maps.Absent
           and then not Is_Declared (W.Meanings.Data (Again))
      then
         return Undeclared;
      end if;
      Meaning_Lists.Append (W.Meanings, R);
      if Use_At = None then
         Maps.Set (W.Cache, Key, W.Meanings.Count - 1);
      else
         Maps.Set (W.Cache_In_Uses, Key, W.Meanings.Count - 1);
      end if;
      return R;
   end Look_Up;

   ---------------------
   --  Types, members --
   ---------------------

   Renamings : Ref_Lists.List;  --  used like a stack

   --  What a renaming, instance or formal package stands for
   function Follow (W : in out World; R : Ref) return Ref is
      T     : Ref := R;
      First : constant Natural := Renamings.Count;
   begin
      --  Marked until the end is found, since names can stand for each other in a circle
      while Is_Symbol (T) and then Sym (T).Target /= None and then not Sym (T).Is_Followed loop
         Sym (T).Is_Followed := True;
         Ref_Lists.Append (Renamings, T);
         T := Name_At (W, T.U, Sym (T).Target, Scope_At (T.U, Item_Of (T).A), T.U, Is_Plain => True).Last;
      end loop;
      for I in First .. Renamings.Count - 1 loop
         Sym (Renamings.Data (I)).Is_Followed := False;
      end loop;
      Renamings.Count := First;
      return T;
   end Follow;

   --  The type that a subtype mark denotes
   function Type_At (W : in out World; R : Token_Range; U : Unit_Access) return Ref is
      K : Integer := R.First;
      T : Ref;
   begin
      if not Is_Set (R) then
         return Nothing;
      end if;
      while K < R.Last and then Kind (U, K) = Keyword and then V (U, K) /= K_Array loop
         K := K + 1;
      end loop;
      if Kind (U, K) /= Identifier or else U.Flag.Data (K).Is_Deep then  --  "Climate : Climate.Reading" names itself
         return Nothing;
      end if;
      U.Flag.Data (K).Is_Deep := True;
      T := Name_At (W, U, K).Last;
      U.Flag.Data (K).Is_Deep := False;
      return (if Is_Kind (T, Type_Symbol) then T else Nothing);
   end Type_At;

   function Type_Of (W : in out World; R : Ref) return Ref is
     (if not Is_Symbol (R)
      then Nothing
      elsif Is_Set (Sym (R).Subtype_Mark)
      then Type_At (W, Sym (R).Subtype_Mark, R.U)
      elsif Sym (R).Of_Type /= None
      then (R.U, Sym (R).Of_Type)
      else Nothing);

   --  Through subtypes and derivations, to the one with structure. Of a private type it is the full view. If the type
   --  behind a subtype is not here (type T is new Integer), it is the last one that is.
   function Base_Type (W : in out World; R : Ref; Depth : Natural := 0) return Ref is
      T : Ref := R;
      P : Ref;
   begin
      if Is_Kind (Completion (W, T), Type_Symbol) then
         T := Completion (W, T);
      end if;
      if not Is_Symbol (T) or else not Is_Set (Sym (T).Definition) or else Depth > 8 then
         return T;
      end if;
      if Sym (T).Is_Subtype or else V (T.U, Sym (T).Definition.First) = K_New then
         P := Type_At (W, Sym (T).Definition, T.U);
         return (if P /= Nothing and then P /= T then Base_Type (W, P, Depth + 1) else T);
      end if;
      return T;
   end Base_Type;

   function Is_Written_As_Private (T : Ref) return Boolean is
     (Is_Set (Sym (T).Definition) and then V (T.U, Sym (T).Definition.First) = K_Private);

   --  `new` in `type T is abstract new ...`
   function Derived_At (T : Ref) return Integer is
      D : constant Token_Range := Sym (T).Definition;
   begin
      for K in D.First .. D.Last - 1 loop
         if V (T.U, K) = K_New then
            return K;
         end if;
         exit when V (T.U, K) not in K_Abstract | K_Limited | K_Synchronized;
      end loop;
      return None;
   end Derived_At;

   --  The first token of the name of what a subtype or a derived type is made from; None for all other types. In a text
   --  with errors it may be no name.
   function Parent_At (T : Ref) return Integer is
      K : Integer := (if Sym (T).Is_Subtype then Sym (T).Definition.First else Derived_At (T));
   begin
      while K >= 0 and then K < Sym (T).Definition.Last and then Kind (T.U, K) = Keyword loop
         K := K + 1;
      end loop;
      return (if K < 0 then None else K);
   end Parent_At;

   --  The type or subtype there; it can be opaque. Nothing for all other types.
   function Parent_Type (W : in out World; T : Ref) return Ref is
      K : constant Integer := Parent_At (T);
      P : Ref;
   begin
      if K = None then
         return Nothing;
      end if;
      if Kind (T.U, K) /= Identifier or else T.U.Flag.Data (K).Is_Deep then  --  as in Type_At
         return Nothing;
      end if;
      T.U.Flag.Data (K).Is_Deep := True;
      P := Name_At (W, T.U, K).Last;
      T.U.Flag.Data (K).Is_Deep := False;
      return P;
   end Parent_Type;

   --  Is the type that T is made from, which is opaque, one of a package in Library_Set? Either `new
   --  Interfaces.Unsigned_8` says so, or, for `new Unsigned_8`, the use clauses there name no other package without a
   --  spec.
   function Is_From_Library (W : in out World; T : Ref) return Boolean is
      K     : constant Integer := Parent_At (T);
      Last  : constant Integer := Name_At (W, T.U, K).Tok;
      Scope : constant Scope_Ref := (T.U, Scope_At (T.U, K));
   begin
      return
        (if Last > K
         then Is_Of_Library (T.U, K, Last - 1)
         else Look_Up (W, Value (T.U, K), Scope.S, T.U, T.U).First = Opaque_Guessed
                and then Uses_Opaque (W, Scope, T.U, None)
                and then not Uses_Opaque (W, Scope, T.U, None, Is_Other => True));
   end Is_From_Library;

   --  Appends R and the types it is made from to Lineage, each as its full declaration if there is one. An extension
   --  has only its own components, so whoever looks for one goes through all of them.
   procedure Append_Lineage (W : in out World; R : Ref) is
      First : constant Natural := Lineage.Count;
      T     : Ref := R;
   begin
      while Is_Kind (T, Type_Symbol) loop
         if Is_Kind (Completion (W, T), Type_Symbol) then
            T := Completion (W, T);
         end if;
         exit when (for some I in First .. Lineage.Count - 1 => Lineage.Data (I) = T);
         Ref_Lists.Append (Lineage, T);
         T := Parent_Type (W, T);
      end loop;
   end Append_Lineage;

   function Is_Tagged (T : Ref) return Boolean is
     (for some K in Sym (T).Definition.First .. Sym (T).Definition.Last - 1 =>
        V (T.U, K) in K_Tagged | K_Interface);

   --  Declarations named N selected from R: a package, object, call, protected object, ...
   --  Opaque, not undeclared, wherever a declaration could be missing for another reason than a mistake in the name: R
   --  or its type is not here, its text has syntax errors, the type is private or has no components, it is tagged and N
   --  can be an operation, or it extends a type that is not here, such as Ada.Finalization.Controlled, and N can be a
   --  component or an operation. Two cases go beyond the members in the text: an instance also has the formals, and a
   --  library unit has its child units. With_Inherited is False where what is declared outright has to be found first,
   --  in all packages.
   function Member (W : in out World; R : Ref; N : Name; With_Inherited : Boolean := True) return Meanings is
      F       : constant Ref := (if Is_Symbol (R) then Follow (W, R) else R);
      T       : Ref;
      M       : Meanings;
      U       : Unit_Access;
      First   : constant Natural := Lineage.Count;
      Is_Open : Boolean := False;
   begin
      if not Is_Symbol (F) then
         return One (Opaque);
      end if;
      case Sym (F).Kind is
         when Package_Symbol =>
            M := Declared_In (F.U, Members_Of (F), N);
            if not Is_Declared (M) and then (Sym (R).Is_Instance or else Sym (R).Is_Formal) then
               M := Declared_In (F.U, Sym (F).Formals, N);
            end if;
            if not Is_Declared (M) and then Is_Main (F) and then Sym (F).Has_Full then
               U := Spec (W, Child (F.U.Name, N));
               if U /= null then
                  M := One (Main (U));
               end if;
            end if;
            if not Is_Declared (M) and then With_Inherited then
               M := Inherited (W, F.U, Members_Of (F), N);
            end if;
            return (if Is_Declared (M) or else F.U.Tree.Source.Problems.Count = 0 then M else One (Opaque));
         when Task_Symbol | Protected_Symbol =>
            T := Canonical (W, F);
            M := Declared_In (T.U, Members_Of (T), N);
            return (if Is_Declared (M) then M else Declared_In (F.U, Members_Of (F), N));
         when Type_Symbol =>
            return One (Opaque);
         when others =>
            if Is_Kind (F, Subprogram_Symbol) and then Sym (F).Inside /= None and then not Is_Set (Sym (F).Subtype_Mark)
            then
               return Declared_In (F.U, Sym (F).Inside, N);
            end if;
            Append_Lineage (W, Type_Of (W, F));
            if Lineage.Count = First then
               return One (Opaque);
            end if;
            for I in First .. Lineage.Count - 1 loop
               T := Lineage.Data (I);
               M := Declared_In (T.U, Members_Of (T), N);
               exit when Is_Declared (M);
               Is_Open := Is_Open or else Is_Tagged (T);  --  then Object.Operation is possible
            end loop;
            Lineage.Count := First;
            return
              (if not Is_Declared (M)
                    and then (Is_Open
                                or else Is_Opaque (Parent_Type (W, T))
                                or else First_In (T.U, Members_Of (T)) = None
                                or else Sym (T).Is_Private
                                or else Is_Written_As_Private (T))
               then One (Opaque)
               else M);
      end case;
   end Member;

   --  A component of T or of the types it is made from
   function Component_Of (W : in out World; T : Ref; N : Name) return Ref is
      First : constant Natural := Lineage.Count;
      R     : Ref;
   begin
      Append_Lineage (W, T);
      for I in First .. Lineage.Count - 1 loop
         R := Lineage.Data (I);
         R.S := First_Of (R.U, Members_Of (R), N);
         exit when R.S /= None;
      end loop;
      Lineage.Count := First;
      return (if R.S = None then Nothing else R);
   end Component_Of;

   Rivals : Ref_Lists.List;  --  used like a stack

   --  Appends to Rivals the literals, and the functions that can be called without arguments, that token K can mean if
   --  the expected type is left aside, each once. Literals do not hide each other, so all scopes are searched, up to
   --  the first with something else of this name, then the used packages. From is what K is selected from, if it is.
   procedure Append_Rivals (W : in out World; U : Unit_Access; K : Integer; From : Ref) is
      N          : constant Name := Value (U, K);
      Chain      : constant Natural := Chains.Count;
      First      : constant Natural := Packages.Count;
      Here       : constant Scope_Ref := (U, Scope_At (U, K));
      Is_Hidden  : Boolean := False;
      P          : Ref;
      Seen       : Maps.Map;

      function Can_Be_Called (R : Ref) return Boolean is
        (Sym (R).Is_Function
           and then (for all I in 0 .. Sym (R).Parameters - 1 => Is_Set (Sym (Parameter_Of (R, I)).Init)));

      procedure Add (M : Meanings) is
         R : Ref := M.First;
         C : Ref;
      begin
         if not Is_Symbol (R) then
            return;
         end if;
         while R.S /= None loop
            C := Canonical (W, R);
            if Sym (R).Kind not in Literal | Subprogram_Symbol then
               Is_Hidden := True;
            elsif (Sym (R).Kind = Literal or else Can_Be_Called (R))
                    and then Maps.Get (Seen, Key_Of (C)) = Maps.Absent
            then
               Maps.Set (Seen, Key_Of (C), 1);
               Ref_Lists.Append (Rivals, C);
            end if;
            exit when not M.Is_All;
            R.S := Sym (R).Next_Same;
         end loop;
      end Add;
   begin
      if V (U, K - 1) = Dot then
         if Is_Symbol (From) then
            Add (Member (W, From, N));
            P := Follow (W, From);
            if Is_Kind (P, Package_Symbol) then
               Add (Inherited (W, P.U, Members_Of (P), N));
            end if;
         end if;
         Maps.Clear (Seen);
         return;
      end if;
      Append_Chain (W, Here);
      for I in Chain .. Chains.Count - 1 loop
         Add (Declared_In (Chains.Data (I).U, Chains.Data (I).S, N));
         exit when Is_Hidden;
         Add (Inherited (W, Chains.Data (I).U, Chains.Data (I).S, N));
      end loop;
      Chains.Count := Chain;
      if not Is_Hidden then
         Append_Used (W, Here, U, Of_Types => True);
         Append_Used (W, Here, U);
         for I in First .. Packages.Count - 1 loop
            P := Packages.Data (I);
            if Is_Kind (P, Type_Symbol) then
               Add (Inherited (W, P.U, P.S, N, Is_Type => True));
            else
               Add (Member (W, P, N, With_Inherited => False));
               P := Follow (W, P);
               if Is_Kind (P, Package_Symbol) then
                  Add (Inherited (W, P.U, Members_Of (P), N));
               end if;
            end if;
         end loop;
         Packages.Count := First;
      end if;
      Maps.Clear (Seen);
   end Append_Rivals;

   ---------------
   --  Overloads --
   ---------------

   --  An argument of a call
   type Argument is record
      A, B : Integer;  --  tokens A .. B - 1, the name included
      Name : Names.Name := Nameless;
   end record;
   package Argument_Lists is new Growing (Argument);
   Arguments : Argument_Lists.List;  --  used like a stack

   function Value_At (A : Argument) return Integer is (if A.Name = Nameless then A.A else A.A + 2);

   --  The arguments between the parenthesis at Open and its counterpart, separated by the commas at depth 0.
   --  argsAt in src/ada/model.js does the same for the page.
   procedure Append_Arguments (U : Unit_Access; Open : Integer) is
      Last  : constant Integer := Close (U, Open);
      Start : Integer := Open + 1;
      Depth : Integer := 0;
   begin
      for K in Open + 1 .. Last loop
         if V (U, K) in Open_Paren | Open_Bracket then
            Depth := Depth + 1;
         elsif V (U, K) in Close_Paren | Close_Bracket and then K < Last then
            Depth := Depth - 1;
         elsif (V (U, K) = Comma and then Depth = 0) or else K = Last then
            if K > Start then
               Argument_Lists.Append
                 (Arguments,
                  (Start,
                   K,
                   (if Kind (U, Start) = Identifier and then V (U, Start + 1) = Arrow
                    then Value (U, Start)
                    else Nameless)));
            end if;
            Start := K + 1;
         end if;
      end loop;
   end Append_Arguments;

   function Parameter_Named (R : Ref; N : Name) return Ref is
   begin
      for I in 0 .. Sym (R).Parameters - 1 loop
         if Sym (Parameter_Of (R, I)).Lower = N then
            return Parameter_Of (R, I);
         end if;
      end loop;
      return Nothing;
   end Parameter_Named;

   --  Types to be told apart. Two different ones never fit each other, so whatever is not certain is not known.
   type Type_Mark is record
      Is_Known : Boolean := False;
      T        : Ref;  --  the canonical declaration, subtypes left out; Nothing for a type of package Standard
      Standard : Name := Nameless;  --  of that type; Integer also for its subtypes
      Class    : Classes := No_Class;  --  what its literals look like, if that is known
      Is_Wide  : Boolean := False;  --  T'Class
   end record;
   Not_Known : constant Type_Mark := (others => <>);

   Integer_Name : constant Name := Name_Of ("integer");

   function Mark_Of_Standard (N : Name) return Type_Mark is
     (if Class_Of (N) = No_Class
      then Not_Known
      else
        (Is_Known => True,
         Standard => (if Image (N) in "natural" | "positive" then Integer_Name else N),
         Class    => Class_Of (N),
         others   => <>));

   function Has_Class (U : Unit_Access; R : Token_Range) return Boolean is
     (for some K in R.First + 1 .. R.Last - 1 => V (U, K - 1) = Tick and then Value (U, K) = Name_Of ("class"));

   --  The same for a type or subtype. A formal type of a generic can stand for any other one outside of it.
   function Mark_Of_Type (W : in out World; R : Ref) return Type_Mark is
      T       : Ref := R;
      B, P    : Ref;
      Is_Wide : Boolean := False;
   begin
      for Depth in 1 .. 20 loop
         if not Is_Kind (T, Type_Symbol) then
            return Not_Known;
         end if;
         T := Canonical (W, T);
         if Sym (T).Is_Formal then
            return Not_Known;
         elsif not Sym (T).Is_Subtype then
            B := Base_Type (W, T);
            return
               X : Type_Mark :=
                 (Is_Known => True, T => T, Is_Wide => Is_Wide, others => <>)
            do
               if Is_Symbol (B) and then Is_Set (Sym (B).Definition) then
                  X.Class :=
                    (case V (B.U, Sym (B).Definition.First) is
                       when K_Range | K_Mod => Whole,
                       when K_Digits | K_Delta => Real,
                       when Open_Paren => Enumeration,
                       when K_Access => Structure,  --  no literal either
                       when K_New =>
                         (if Parent_Type (W, B) = Opaque_Standard then Class_Of (Value (B.U, Parent_At (B))) else No_Class),
                       when others => (if Is_Record (B) then Structure else No_Class));
               end if;
            end return;
         end if;
         Is_Wide := Is_Wide or else Has_Class (T.U, Sym (T).Definition);
         P := Parent_Type (W, T);
         if P = Opaque_Standard then
            return Mark_Of_Standard (Value (T.U, Parent_At (T)));
         end if;
         T := P;
      end loop;
      return Not_Known;
   end Mark_Of_Type;

   --  The same for tokens R, a subtype mark with all that can stand around it. What is behind an access type is not
   --  that type, and arrays without a name have none.
   function Mark_At (W : in out World; U : Unit_Access; R : Token_Range) return Type_Mark is
      K : Integer := R.First;
      T : Ref;
   begin
      if not Is_Set (R) then
         return Not_Known;
      end if;
      while K < R.Last and then Kind (U, K) = Keyword loop
         if V (U, K) in K_Access | K_Array then
            return Not_Known;
         end if;
         K := K + 1;
      end loop;
      T := Type_At (W, R, U);
      if T = Nothing then
         return
           (if K < R.Last
                 and then V (U, K + 1) /= Dot
                 and then Look_Up (W, Value (U, K), Scope_At (U, K), U, U).First = Opaque_Standard
            then Mark_Of_Standard (Value (U, K))
            else Not_Known);
      end if;
      return X : Type_Mark := Mark_Of_Type (W, T) do
         X.Is_Wide := X.Is_Wide or else Has_Class (U, R);
      end return;
   end Mark_At;

   --  The type of an object, parameter, component or literal, or of the result of a function
   function Mark_Of (W : in out World; R : Ref) return Type_Mark is
     (if not Is_Symbol (R) or else Sym (R).Is_Instance
      then Not_Known
      elsif Is_Set (Sym (R).Subtype_Mark)
      then Mark_At (W, R.U, Sym (R).Subtype_Mark)
      elsif Sym (R).Of_Type /= None
      then Mark_Of_Type (W, (R.U, Sym (R).Of_Type))
      else Not_Known);

   --  The type of the components of R, an array or a function without parameters that returns one
   function Mark_Of_Element (W : in out World; R : Ref) return Type_Mark is
      X     : constant Type_Mark := Mark_Of (W, R);
      U     : Unit_Access := R.U;
      Range_Of : Token_Range := Sym (R).Subtype_Mark;
      B     : Ref;
      K     : Integer;
   begin
      if X.Is_Known and then X.T = Nothing then
         return (if X.Class = Letters and then Image (X.Standard) = "string"
                 then Mark_Of_Standard (Name_Of ("character"))
                 else Not_Known);
      elsif X.Is_Known then
         B := Base_Type (W, X.T);
         U := B.U;
         Range_Of := Sym (B).Definition;
      end if;
      K := Range_Of.First;
      while K >= 0 and then K < Range_Of.Last and then V (U, K) in K_Constant | K_Aliased loop
         K := K + 1;
      end loop;
      if K < 0 or else V (U, K) /= K_Array or else V (U, K + 1) /= Open_Paren then
         return Not_Known;
      end if;
      K := Close (U, K + 1) + 1;
      return (if V (U, K) = K_Of then Mark_At (W, U, (K + 1, Range_Of.Last)) else Not_Known);
   end Mark_Of_Element;

   --  An entry family with parameters: they are in a second pair of parentheses, behind the index.
   function Is_Family (R : Ref) return Boolean is
     (Is_Kind (R, Subprogram_Symbol)
        and then Sym (R).Is_Entry
        and then V (R.U, Sym (R).Tok + 1) = Open_Paren
        and then V (R.U, Close (R.U, Sym (R).Tok + 1) + 1) = Open_Paren);

   --  What is known about an argument
   type Operand_Kinds is
     (Any,  --  nothing
      Plain,  --  Mark is its type
      Token,  --  a number, string, character, True or False: Mark.Class says which
      Named);  --  token K is a literal of an enumeration, or perhaps a function of the same name
   type Operand is record
      Kind : Operand_Kinds := Any;
      Mark : Type_Mark;
      K    : Integer := None;
      R    : Ref;  --  of Named: the literal that was found first
      From : Ref;  --  what it is selected from, if it is
   end record;
   package Operand_Lists is new Growing (Operand);
   Operands : Operand_Lists.List;  --  used like a stack

   Nesting     : Natural := 0;  --  of calls whose arguments are being looked at
   Max_Nesting : constant := 8;  --  protects the stack, and keeps nested calls from taking long

   function Is_Shared (W : World; N : Name) return Boolean is (Is_In (W.Shared, N));

   function Operand_Of (W : in out World; U : Unit_Access; A : Argument) return Operand is
      From  : constant Integer := Value_At (A);
      Last  : constant Integer := A.B - 1;
      Known : constant Natural := Unsure.Count;
      N     : Name_End;
      R     : Ref;
      Open  : Integer;

      function As_Token (C : Classes) return Operand is
        ((Kind => Token, Mark => (Class => C, others => <>), others => <>));
      function As_Plain (M : Type_Mark) return Operand is
        (if M.Is_Known then (Kind => Plain, Mark => M, others => <>) else (others => <>));
      function Class_Of_Number (U : Unit_Access; K : Integer) return Classes is
        (if Ada.Strings.Fixed.Index (Image (U, K), ".") > 0 then Real else Whole);
   begin
      if From = Last then
         case Kind (U, From) is
            when Number => return As_Token (Class_Of_Number (U, From));
            when Text => return As_Token (Letters);
            when Char => return As_Token (Letter);
            when others =>
               if Image (Value (U, From)) in "true" | "false" then
                  return As_Token (Truth);
               end if;
         end case;
      end if;
      if From > Last or else Kind (U, From) /= Identifier or else Nesting >= Max_Nesting then
         return (others => <>);
      end if;
      Nesting := Nesting + 1;
      N := Name_At (W, U, From);
      Nesting := Nesting - 1;
      if Unsure.Count > Known then  --  whoever asks about that call itself will find out again
         Unsure.Count := Known;
         return (others => <>);
      end if;
      R := N.Last;
      Open := (if V (U, N.Tok + 1) = Tick then N.Tok + 2 else N.Tok + 1);
      if R = Opaque_Standard and then N.Tok = From and then V (U, Open) = Open_Paren and then Close (U, Open) = Last then
         return As_Plain (Mark_Of_Standard (Value (U, From)));  --  Boolean'(X)
      elsif not Is_Symbol (R) then
         return (others => <>);
      end if;
      if Is_Kind (R, Type_Symbol) then  --  T (X) or T'(X)
         return
           (if V (U, Open) = Open_Paren and then Close (U, Open) = Last then As_Plain (Mark_Of_Type (W, R)) else (others => <>));
      elsif N.Tok = Last then
         if Sym (R).Kind = Literal
              or else (Sym (R).Kind = Subprogram_Symbol and then Is_Shared (W, Value (U, Last)))
         then
            return
              (Kind   => Named,
               K      => Last,
               R      => R,
               From   =>
                 (if Last = From
                  then Nothing
                  elsif Last = From + 2
                  then Look_Up (W, Value (U, From), Scope_At (U, From), U, U).First
                  else Opaque),
               others => <>);
         elsif Sym (R).Kind = Subprogram_Symbol then
            return
              (if Sym (R).Is_Function
                    and then (for all I in 0 .. Sym (R).Parameters - 1 => Is_Set (Sym (Parameter_Of (R, I)).Init))
               then As_Plain (Mark_Of (W, R))
               else (others => <>));
         elsif Sym (R).Kind = Object
                 and then Sym (R).Is_Constant
                 and then not Is_Set (Sym (R).Subtype_Mark)
                 and then Sym (R).Init.Last - Sym (R).Init.First = 1
                 and then Kind (R.U, Sym (R).Init.First) = Number
         then
            return As_Token (Class_Of_Number (R.U, Sym (R).Init.First));  --  a named number
         end if;
         return (if Sym (R).Kind in Object | Parameter | Component then As_Plain (Mark_Of (W, R)) else (others => <>));
      elsif Open = N.Tok + 1 and then V (U, Open) = Open_Paren and then Close (U, Open) = Last then
         if Sym (R).Kind = Subprogram_Symbol and then Sym (R).Parameters > 0 then
            return (if Sym (R).Is_Function then As_Plain (Mark_Of (W, R)) else (others => <>));
         elsif Sym (R).Kind in Object | Parameter | Component | Subprogram_Symbol
                 and then not Sym (R).Is_Instance
                 and then not (for some K in Open + 1 .. Last - 1 => V (U, K) in Dots | K_Range)  --  no slice
                 and then not
                        (for some K in Open + 1 .. Last - 1 =>
                           Is_Kind (Name_At (W, U, K, Scope_At (U, K), U, Is_Plain => True).Last, Type_Symbol))
         then
            return As_Plain (Mark_Of_Element (W, R));
         end if;
      end if;
      return (others => <>);
   end Operand_Of;

   --  Is one of two tagged types made from the other, or can that not be known?
   function Is_Related (W : in out World; X, Y : Ref) return Boolean is
      --  Append_Lineage does not follow them.
      function Has_Interfaces (T : Ref) return Boolean is
        (for some K in Sym (T).Definition.First .. Sym (T).Definition.Last - 1 => V (T.U, K) in K_And | K_Interface);

      function Is_Made_From (T, Parent : Ref) return Boolean is
         First : constant Natural := Lineage.Count;
         P     : Ref;
         Found : Boolean := False;
      begin
         Append_Lineage (W, T);
         for I in First .. Lineage.Count - 1 loop
            Found := Found or else Canonical (W, Lineage.Data (I)) = Parent;
         end loop;
         if not Found and then Lineage.Count > First then
            P := Parent_Type (W, Lineage.Data (Lineage.Count - 1));
            Found := P /= Nothing and then P /= Opaque_Standard;
         end if;
         Found := Found or else (for some I in First .. Lineage.Count - 1 => Has_Interfaces (Lineage.Data (I)));
         Lineage.Count := First;
         return Found;
      end Is_Made_From;

   begin
      return Is_Made_From (X, Y) or else Is_Made_From (Y, X);
   end Is_Related;

   function May_Fit (W : in out World; P : Type_Mark; X : Type_Mark) return Boolean is
     (if not P.Is_Known or else not X.Is_Known
      then True
      elsif P.T = Nothing or else X.T = Nothing
      then P.T = X.T and then P.Class = X.Class
      elsif P.Is_Wide or else X.Is_Wide
      then Is_Related (W, P.T, X.T)
      else P.T = X.T);

   --  Can this argument be meant for a parameter of type P? Only plain mismatches count: everything that is not known
   --  may fit.
   function May_Fit (W : in out World; P : Type_Mark; U : Unit_Access; X : Operand) return Boolean is

      --  Literals go with the types made from theirs too.
      function Is_Of (R : Ref) return Boolean is
        (if Sym (R).Kind = Literal
         then P.T /= Nothing and then Base_Type (W, Type_Of (W, R)) = Base_Type (W, P.T)
         else May_Fit (W, P, Mark_Of (W, R)));

      First : constant Natural := Rivals.Count;
   begin
      if not P.Is_Known then
         return True;
      end if;
      case X.Kind is
         when Any =>
            return True;
         when Plain =>
            return May_Fit (W, P, X.Mark);
         when Token =>
            return
              P.Class = No_Class
                or else P.Class = X.Mark.Class
                or else (P.Class = Enumeration and then X.Mark.Class = Letter);
         when Named =>
            if not Is_Shared (W, Value (U, X.K)) then
               return Is_Of (X.R);
            elsif X.From = Opaque then
               return True;
            end if;
            Append_Rivals (W, U, X.K, X.From);
            return Found : Boolean := Rivals.Count = First do
               for I in First .. Rivals.Count - 1 loop
                  Found := Found or else Is_Of (Rivals.Data (I));
               end loop;
               Rivals.Count := First;
            end return;
      end case;
   end May_Fit;

   --  A subprogram or literal that a name can mean. Of a subprogram that a derived type inherits, To is that type, and
   --  stands where the declaration says Of_Type.
   type Choice is record
      R           : Ref;
      Of_Type, To : Ref;
   end record;
   package Choice_Lists is new Growing (Choice);
   Choices : Choice_Lists.List;  --  used like a stack

   function Mark_In (W : in out World; C : Choice; R : Ref) return Type_Mark is
   begin
      return X : Type_Mark := Mark_Of (W, R) do
         if C.To /= Nothing and then X.Is_Known and then X.T = C.Of_Type then
            X.T := C.To;
         end if;
      end return;
   end Mark_In;

   --  Do two subprograms have the same types of parameters and result, so that the nearer one hides the other?
   function Is_Homograph (W : in out World; X, Y : Choice) return Boolean is
      function Is_Same (A, B : Type_Mark) return Boolean is
        (A.Is_Known and then B.Is_Known and then A.T = B.T and then A.Standard = B.Standard and then A.Is_Wide = B.Is_Wide);
   begin
      return
        Sym (X.R).Kind = Subprogram_Symbol
          and then Sym (Y.R).Kind = Subprogram_Symbol
          and then not Sym (X.R).Is_Instance
          and then not Sym (Y.R).Is_Instance
          and then Sym (X.R).Has_Profile
          and then Sym (Y.R).Has_Profile
          and then Sym (X.R).Is_Function = Sym (Y.R).Is_Function
          and then Sym (X.R).Parameters = Sym (Y.R).Parameters
          and then (for all I in 0 .. Sym (X.R).Parameters - 1 =>
                      Is_Same (Mark_In (W, X, Parameter_Of (X.R, I)), Mark_In (W, Y, Parameter_Of (Y.R, I))))
          and then (not Sym (X.R).Is_Function or else Is_Same (Mark_In (W, X, X.R), Mark_In (W, Y, Y.R)));
   end Is_Homograph;

   --  Appends to Choices all subprograms and literals that the name at token K of U can mean in Here if arguments and
   --  expected type are left aside, each once, those of inner scopes first. Look_Up stops at the first scope that has
   --  the name, but overloads only hide each other if they have the same types, and those of two used packages never.
   --  Something else of this name hides all that is further out. From is what K is selected from, if it is.
   procedure Append_Choices (W : in out World; U : Unit_Access; K : Integer; Here : Scope_Ref; From : Ref) is
      N          : constant Name := Value (U, K);
      Start      : constant Natural := Choices.Count;
      Chain      : constant Natural := Chains.Count;
      First      : constant Natural := Packages.Count;
      Is_Hidden  : Boolean := False;
      Is_Direct  : Boolean := True;  --  not by a use clause
      Direct_End : Natural := Start;  --  the choices ahead of it are directly visible and from scopes further in
      P          : Ref;
      Above      : Name;

      --  Is R the body of something in the same scope?
      function Is_Declared_Before (R : Ref) return Boolean is
         D : constant Ref := (if Sym (R).Side = In_Body then Canonical (W, R) else R);
      begin
         return D /= R and then D.U = R.U and then Sym (D).Scope = Sym (R).Scope;
      end Is_Declared_Before;

      procedure Add (C : Choice) is
      begin
         if (for some I in Start .. Choices.Count - 1 =>
               Canonical (W, Choices.Data (I).R) = Canonical (W, C.R) and then Choices.Data (I).To = C.To)
              or else (Sym (C.R).Is_Generic and then Choices.Count > Start)
              or else (for some I in Start .. Direct_End - 1 => Is_Homograph (W, Choices.Data (I), C))
         then
            return;
         end if;
         Choice_Lists.Append (Choices, C);
      end Add;

      procedure Consider (M : Meanings) is
         R : Ref := M.First;
      begin
         if not Is_Symbol (R) then
            return;
         end if;
         while R.S /= None loop
            if Sym (R).Kind not in Literal | Subprogram_Symbol then
               Is_Hidden := Is_Hidden or else Is_Direct;
            elsif not Is_Declared_Before (R) then
               Add ((R => R, others => <>));
               Is_Hidden := Is_Hidden or else (Is_Direct and then Sym (R).Is_Generic);
            end if;
            exit when not M.Is_All;
            R.S := Sym (R).Next_Same;
         end loop;
      end Consider;

      --  What type T inherits, and with Is_Own its own operations. What it overrides itself is among the choices.
      procedure Consider_Type (T : Ref; Is_Own : Boolean) is
         First : constant Natural := Lineage.Count;
         D     : constant Ref := Canonical (W, T);
         Own   : constant Natural := Choices.Count;
         A     : Ref;
         M     : Meanings;
         C     : Choice;
         Upto  : Natural;
      begin
         Append_Lineage (W, T);
         for L in First + (if Is_Own then 0 else 1) .. Lineage.Count - 1 loop
            A := Lineage.Data (L);
            Upto := Choices.Count;
            for Of_Private in Boolean loop  --  the private view can be in another scope than the full one
               exit when Of_Private and then Canonical (W, A) = A;
               A := (if Of_Private then Canonical (W, A) else A);
               M := Declared_In (A.U, Sym (A).Scope, N);
               while Is_Symbol (M.First) and then M.First.S /= None loop
                  if Belongs (W, One (M.First), A) or else Belongs (W, One (M.First), Lineage.Data (L)) then
                     C :=
                       (if L = First or else Sym (M.First).Kind = Literal
                        then (R => M.First, others => <>)
                        else (R => M.First, Of_Type => Canonical (W, A), To => D));
                     if not Is_Declared_Before (M.First)
                          and then not (for some I in Start .. Upto - 1 =>
                                          (I >= Own
                                             or else (Choices.Data (I).R.U = T.U
                                                        and then Sym (Choices.Data (I).R).Scope = Sym (T).Scope)
                                             or else (Choices.Data (I).R.U = D.U
                                                        and then Sym (Choices.Data (I).R).Scope = Sym (D).Scope))
                                            and then Is_Homograph (W, Choices.Data (I), C))
                     then
                        Add (C);
                     end if;
                  end if;
                  M.First.S := Sym (M.First).Next_Same;
               end loop;
            end loop;
         end loop;
         Lineage.Count := First;
      end Consider_Type;

      --  What the types derived in a scope inherit
      procedure Consider_Types (U : Unit_Access; S : Integer) is
         O : constant Segment := Origins (W, U, S, Is_Type => False);
         T : Ref;
      begin
         if (for some I in O.First .. O.Last - 1 =>
               Is_Symbol (W.Origins.Data (I))
                 and then (for some X of Two_Refs'(W.Origins.Data (I), Canonical (W, W.Origins.Data (I))) =>
                             Is_Declared (Declared_In (X.U, Sym (X).Scope, N))))
         then
            T := (U, First_In (U, S));
            while T.S /= None loop
               if Is_Kind (T, Type_Symbol) and then not Sym (T).Is_Subtype and then Derived_At (T) /= None then
                  Consider_Type (T, Is_Own => False);
               end if;
               Next (T);
            end loop;
         end if;
      end Consider_Types;

      procedure Consider_Package (R : Ref) is
         F : constant Ref := Follow (W, R);
      begin
         Consider (Member (W, R, N, With_Inherited => False));
         if Is_Kind (F, Package_Symbol) then
            Consider_Types (F.U, Members_Of (F));
         end if;
      end Consider_Package;
   begin
      if V (U, K - 1) = Dot then
         if Is_Symbol (From) then
            Consider_Package (From);
         end if;
         return;
      end if;
      Append_Chain (W, Here);
      for I in Chain .. Chains.Count - 1 loop
         Consider (Declared_In (Chains.Data (I).U, Chains.Data (I).S, N));
         P := Owner_Of (Chains.Data (I));
         if Is_Main (P) and then Sym (P).Lower = N then
            Consider (One (P));
         end if;
         exit when Is_Hidden;
         Consider_Types (Chains.Data (I).U, Chains.Data (I).S);
         Direct_End := Choices.Count;
      end loop;
      Chains.Count := Chain;
      if not Is_Hidden then
         Consider (Declared_In (U, 0, N));
         Above := Nameless;
         loop  --  `with N`, and `with A.N` in A and below it, as in Look_Up_New
            if Is_Withed (W, U, (if Above = Nameless then N else Child (Above, N))) then
               P := (null, None);
               if Spec (W, (if Above = Nameless then N else Child (Above, N))) /= null then
                  P := Main (Spec (W, (if Above = Nameless then N else Child (Above, N))));
               end if;
               Consider (One (P));
            end if;
            Above := (if Above = Nameless then U.Name else Parent (Above));
            exit when Above = Nameless;
         end loop;
         Direct_End := Choices.Count;
      end if;
      if not Is_Hidden then
         Is_Direct := False;
         Append_Used (W, Here, U);
         for I in First .. Packages.Count - 1 loop
            Consider_Package (Packages.Data (I));
         end loop;
         Packages.Count := First;
         Append_Used (W, Here, U, Of_Types => True);
         for I in First .. Packages.Count - 1 loop
            Consider_Type (Packages.Data (I), Is_Own => True);
         end loop;
         Packages.Count := First;
      end if;
   end Append_Choices;

   procedure Find_Meanings
     (W : in out World; U : Unit_Access; K : Integer; From : Ref; List : in out Ref_Lists.List; Is_All : out Boolean)
   is
      First : constant Natural := Choices.Count;
      Start : constant Natural := List.Count;
      Here  : constant Scope_Ref := (U, Scope_At (U, K));
      C     : Ref;
   begin
      Append_Choices (W, U, K, Here, From);
      for I in First .. Choices.Count - 1 loop
         C := Canonical (W, Choices.Data (I).R);
         if (for all J in Start .. List.Count - 1 => List.Data (J) /= C) then
            Ref_Lists.Append (List, C);
         end if;
      end loop;
      Choices.Count := First;
      Is_All := (if V (U, K - 1) = Dot then Is_Symbol (From) else not Uses_Opaque (W, Here, U, None));
   end Find_Meanings;

   --  Can the name at token K, taken for Callee, mean subprograms of other scopes too? Then a call is not called wrong.
   --  A dotted name says itself which scope is meant.
   function Has_Other (W : in out World; U : Unit_Access; K : Integer; Callee : Ref) return Boolean is
      function Is_Beside (X, Y : Ref) return Boolean is (X.U = Y.U and then Sym (X).Scope = Sym (Y).Scope);

      First : constant Natural := Choices.Count;
   begin
      if not Is_Symbol (Callee) or else V (U, K + 1) = Dot or else V (U, K - 1) = Dot then
         return False;
      end if;
      Append_Choices (W, U, K, (U, Scope_At (U, K)), Nothing);
      return
         Found : constant Boolean :=
           (for some I in First .. Choices.Count - 1 =>
              Sym (Choices.Data (I).R).Kind = Subprogram_Symbol
                and then not Is_Beside (Canonical (W, Choices.Data (I).R), Canonical (W, Callee)))
      do
         Choices.Count := First;
      end return;
   end Has_Other;

   --  Can Choice be called with this number of arguments with these names? They are the last ones in Arguments.
   function Fits (W : in out World; Choice : Ref; First_Argument : Natural) return Boolean is
      R      : constant Ref :=  --  an instance has the parameters of the generic
        (if Is_Kind (Choice, Subprogram_Symbol) and then Sym (Choice).Is_Instance
         then Follow (W, Choice)
         else Choice);
      Count  : constant Natural := Arguments.Count - First_Argument;
      Needed : Natural := 0;
   begin
      if Is_Opaque (R) or else Is_Family (R) then
         return True;
      elsif not Is_Kind (R, Subprogram_Symbol)
              or else not Sym (R).Has_Profile
              or else Count > Sym (R).Parameters
      then
         return False;
      end if;
      for I in 0 .. Sym (R).Parameters - 1 loop
         Needed := Needed + (if Is_Set (Sym (Parameter_Of (R, I)).Init) then 0 else 1);
      end loop;
      return
        Needed <= Count
          and then (for all I in First_Argument .. Arguments.Count - 1 =>
                      Arguments.Data (I).Name = Nameless
                        or else Parameter_Named (R, Arguments.Data (I).Name) /= Nothing);
   end Fits;

   --  Can what stands behind a call of R without arguments be an index, as in `F (1)` for the first component?
   function Can_Be_Indexed (W : in out World; R : Ref) return Boolean is
      X : Type_Mark;
      B : Ref;
   begin
      if not Is_Kind (R, Subprogram_Symbol)
           or else not Sym (R).Is_Function
           or else (for some I in 0 .. Sym (R).Parameters - 1 => not Is_Set (Sym (Parameter_Of (R, I)).Init))
      then
         return False;
      end if;
      X := Mark_Of (W, R);
      if not X.Is_Known then
         return True;
      elsif X.T = Nothing then
         return X.Class = Letters;
      end if;
      B := Base_Type (W, X.T);
      return
        X.Class = No_Class
          and then (not Is_Symbol (B)
                      or else not Is_Set (Sym (B).Definition)
                      or else V (B.U, Sym (B).Definition.First) in K_Array | K_Access | K_New | K_Private);
   end Can_Be_Indexed;

   --  How a name is used
   type Uses is
     (Called,  --  perhaps without arguments
      Mentioned,  --  as in P'Access, `renames P` or `new G (P)`: there are no arguments that tell which one is meant
      Of_Result);  --  F'Result

   function Use_Of (U : Unit_Access; K : Integer) return Uses is
      S     : Integer := K;
      Depth : Natural := 0;
   begin
      if V (U, K + 1) = Tick and then K + 2 < Size (U) then
         if V (U, K + 2) = Open_Paren then
            return Called;
         end if;
         declare
            A : constant String := Unicode_Text.Lower (Image (U, K + 2));
         begin
            return
              (if A = "result"
               then Of_Result
               elsif A in "old" | "image" | "img" | "loop_entry" | "first" | "last" | "length" | "range" | "valid"
               then Called
               else Mentioned);
         end;
      end if;
      while V (U, S - 1) = Dot loop
         S := S - 2;
      end loop;
      if V (U, S - 1) in K_Renames | K_New | K_Is then
         return Mentioned;
      elsif V (U, K + 1) = Open_Paren then
         return Called;
      end if;
      --  Is it a whole argument of `new G (...)` or of a pragma?
      if V (U, K + 1) not in Comma | Close_Paren or else V (U, S - 1) not in Comma | Open_Paren | Arrow then
         return Called;
      end if;
      S := S - 1;
      while S > 0 loop
         case V (U, S) is
            when Close_Paren => Depth := Depth + 1;
            when Open_Paren =>
               exit when Depth = 0;
               Depth := Depth - 1;
            when Semicolon => return Called;
            when others => null;
         end case;
         S := S - 1;
      end loop;
      S := S - 1;
      while V (U, S - 1) = Dot loop
         S := S - 2;
      end loop;
      return (if V (U, S - 1) in K_New | K_Pragma then Mentioned else Called);
   end Use_Of;

   --  Can R, a subprogram that is called at token K, stand there as a procedure or as a function? A statement is no
   --  call of a function, and an expression none of a procedure. True if the tokens around the call do not say it.
   function Goes_There (R : Ref; U : Unit_Access; K : Integer) return Boolean is
      S : Integer := K;
      E : constant Integer := (if V (U, K + 1) = Open_Paren then Close (U, K + 1) else K);
   begin
      if not Is_Kind (R, Subprogram_Symbol) or else Sym (R).Is_Instance then
         return True;
      end if;
      while V (U, S - 1) = Dot loop
         S := S - 2;
      end loop;
      if V (U, S - 1) in Semicolon | K_Begin | K_Then | K_Else | K_Loop | K_Do and then V (U, E + 1) = Semicolon then
         return not Sym (R).Is_Function;
      elsif V (U, S - 1) in Assign | K_Return | K_If | K_Elsif | K_While | K_Case | Equal | Not_Equal
           or else (E > K and then V (U, E + 1) = Dot)
      then
         return Sym (R).Is_Function;
      end if;
      return True;
   end Goes_There;

   --  Overloads: choose by argument count, names and types
   --  The one of M that token K of U means, looked up in Here or selected from From:
   --    1. the only one there is, or the one that this token declares;
   --    2. those of all visible ones (Append_Choices) that can take this number of arguments with these names (Fits)
   --       and are a function where one is needed, and of them those whose types are possible. A body counts only if its
   --       declaration is not among them;
   --    3. if nothing fits, the first one that fits but for the types, else the first one that is no body and can stand
   --       there, else the first. The call is wrong, but the name is known.
   --  K is Unsure if several are left, or none although there are several or a used package is not here.
   --  Literals are left to Settle_Literals, together with the functions that could be meant instead of them.
   function Pick
     (W : in out World; M : Meanings; U : Unit_Access; K : Integer; Here : Scope_Ref; From : Ref := Nothing) return Ref
   is
      First_Argument : constant Natural := Arguments.Count;
      First_Operand  : constant Natural := Operands.Count;
      First_Choice   : constant Natural := Choices.Count;
      Own            : constant Integer := (if K in 0 .. Size (U) - 1 then U.Flag.Data (K).Declared else None);
      Is_Call        : constant Boolean := V (U, K + 1) = Open_Paren;

      function Following (R : Ref) return Ref is
        (if Sym (R).Next_Same = None then Nothing else (R.U, Sym (R).Next_Same));

      function Takes_Arguments (C : Choice) return Boolean is
         P : Ref;
      begin
         if Sym (C.R).Is_Instance or else Is_Family (C.R) then  --  its types can be formals of the generic
            return True;
         end if;
         for I in First_Argument .. Arguments.Count - 1 loop
            P :=
              (if Arguments.Data (I).Name = Nameless
               then Parameter_Of (C.R, I - First_Argument)
               else Parameter_Named (C.R, Arguments.Data (I).Name));
            if P /= Nothing
                 and then not May_Fit
                                (W, Mark_In (W, C, P), U, Operands.Data (First_Operand + I - First_Argument))
            then
               return False;
            end if;
         end loop;
         return True;
      end Takes_Arguments;

      --  Of several declarations ahead of `F'Result` the last one
      function Nearest return Ref is
         R : Ref := Nothing;
      begin
         for I in First_Choice .. Choices.Count - 1 loop
            if Choices.Data (I).R.U = U
                 and then Sym (Choices.Data (I).R).Tok < K
                 and then (R = Nothing or else Sym (R).Tok < Sym (Choices.Data (I).R).Tok)
            then
               R := Choices.Data (I).R;
            end if;
         end loop;
         return R;
      end Nearest;

      --  Only what the scope of M.First has
      procedure Append_Own is
         R : Ref := M.First;
      begin
         while R /= Nothing loop
            if not (Sym (R).Side = In_Body
                      and then Canonical (W, R) /= R
                      and then Canonical (W, R).U = R.U
                      and then Sym (Canonical (W, R)).Scope = Sym (R).Scope)
            then
               Choice_Lists.Append (Choices, (R => R, others => <>));
            end if;
            R := (if M.Is_All then Following (R) else Nothing);
         end loop;
      end Append_Own;

      Is_Alone   : Boolean;
      Is_Literal : Boolean;  --  Settle_Literals decides
      R          : Ref := Nothing;
      C          : Choice;
      Upto       : Natural;  --  the choices First_Choice .. Upto - 1 are all, those behind them what fits
      First_Fit  : Ref := Nothing;  --  by number and names of arguments
      Result     : Ref;
      In_Use     : Uses;
   begin
      if not Is_Symbol (M.First) then
         return M.First;
      end if;
      Is_Alone := not M.Is_All or else Sym (M.First).Next_Same = None;
      if Own /= None and then not Is_Alone then
         R := M.First;
         while R /= Nothing loop
            if R = (U, Own) then
               return R;
            end if;
            R := Following (R);
         end loop;
      end if;
      if Sym (M.First).Kind not in Subprogram_Symbol | Literal
           or else U.Flag.Data (K).Use_At /= None
           or else Own /= None
           or else V (U, K - 1) in K_Accept | K_End | K_For
      then
         if Is_Alone then
            return M.First;
         end if;
         Append_Own;
      elsif Is_In (W.Overloaded, Value (U, K)) then
         Append_Choices (W, U, K, Here, From);
         if (for all I in First_Choice .. Choices.Count - 1 =>
               Canonical (W, Choices.Data (I).R) /= Canonical (W, M.First))
         then
            Append_Own;
         end if;
         if not Is_Call
              and then (for some I in First_Choice .. Choices.Count - 1 => Sym (Choices.Data (I).R).Kind = Literal)
         then
            Choices.Count := First_Choice;
            if Is_Alone then
               return M.First;
            end if;
            Append_Own;
         end if;
      elsif Is_Alone and then (not Is_Call or else V (U, K - 1) = Dot) then
         return M.First;
      else
         Append_Own;
      end if;
      In_Use := (if Is_Kind (M.First, Subprogram_Symbol) then Use_Of (U, K) else Called);
      Upto := Choices.Count;
      Is_Literal :=
        (if Is_Call
         then (for all I in First_Choice .. Upto - 1 => Sym (Choices.Data (I).R).Kind /= Subprogram_Symbol)
         else (for some I in First_Choice .. Upto - 1 => Sym (Choices.Data (I).R).Kind /= Subprogram_Symbol));
      if In_Use = Of_Result and then Nearest /= Nothing then
         Result := Nearest;
         Choices.Count := First_Choice;
         return Result;
      end if;
      if Is_Call then
         Append_Arguments (U, K + 1);
      end if;
      for I in First_Choice .. Upto - 1 loop
         C := Choices.Data (I);
         if In_Use /= Called
              or else (Goes_There (C.R, U, K)
                         and then (Fits (W, C.R, First_Argument)
                                     or else (Is_Call
                                                and then (for all A in First_Argument .. Arguments.Count - 1 =>
                                                            Arguments.Data (A).Name = Nameless)
                                                and then Can_Be_Indexed (W, C.R))))
         then
            Choice_Lists.Append (Choices, C);
         end if;
      end loop;
      if Choices.Count > Upto then
         First_Fit := Choices.Data (Upto).R;
      end if;
      Is_Alone :=
        (for all I in First_Choice .. Upto - 1 =>
           Canonical (W, Choices.Data (I).R) = Canonical (W, Choices.Data (First_Choice).R));
      if Is_Call and then In_Use = Called and then Choices.Count > Upto then
         for I in First_Argument .. Arguments.Count - 1 loop
            Operand_Lists.Append (Operands, Operand_Of (W, U, Arguments.Data (I)));
         end loop;
         declare
            Rest : Natural := Upto;
         begin
            for I in Upto .. Choices.Count - 1 loop
               C := Choices.Data (I);
               if not Fits (W, C.R, First_Argument) or else Takes_Arguments (C) then
                  Choices.Data (Rest) := C;
                  Rest := Rest + 1;
               end if;
            end loop;
            Choices.Count := Rest;
         end;
      end if;
      if not Is_Literal
           and then
         (if Choices.Count = Upto
          then not Is_Alone
                 or else (Is_Call and then V (U, K - 1) /= Dot and then Is_Kind (M.First, Subprogram_Symbol)
                            and then not Sym (M.First).Is_Generic
                            and then not Sym (M.First).Is_Instance
                            and then Uses_Opaque (W, Here, U, None))
          else (for some I in Upto + 1 .. Choices.Count - 1 =>
                  Canonical (W, Choices.Data (I).R) /= Canonical (W, Choices.Data (Upto).R)))
      then
         Token_Lists.Append (Unsure, (U, K));
      end if;
      Result := M.First;
      if Choices.Count > Upto then
         Result := Choices.Data (Upto).R;
      elsif First_Fit /= Nothing then
         Result := First_Fit;
      else
         for Is_Strict in Boolean loop
            for I in reverse First_Choice .. Upto - 1 loop
               C := Choices.Data (I);
               if Sym (C.R).Side /= In_Body
                    and then (not Is_Strict
                                or else (Goes_There (C.R, U, K)
                                           and then (not Is_Call or else Sym (C.R).Kind /= Literal))) then
                  Result := C.R;
               end if;
            end loop;
         end loop;
      end if;
      Choices.Count := First_Choice;
      Arguments.Count := First_Argument;
      Operands.Count := First_Operand;
      return Result;
   end Pick;

   ------------------
   --  Dotted names --
   ------------------

   --  The name that starts at token K. What its parts mean is left in Parts and
   --  Skipped. After a call the parts go on from the result type, which Member finds through Type_Of. An array type has
   --  no members, so what is selected behind an index is opaque.
   function Read_Name
     (W : in out World; U : Unit_Access; K : Integer; Scope : Integer; Scope_Unit : Unit_Access; Is_Plain : Boolean)
      return Name_End
   is
      M         : Meanings;
      Sym, From : Ref;
      At_Token  : Integer := K;
      N         : Integer;
   begin
      if K not in 0 .. Size (U) - 1 then
         return (Nothing, K);
      end if;
      M :=
        Look_Up
          (W,
           (if Kind (U, K) in Text | Char then Name_Of (Unicode_Text.Lower (Image (U, K))) else Value (U, K)),
           Scope,
           Scope_Unit,
           U,
           U.Flag.Data (K).Use_At);
      Sym := (if Is_Declared (M) then Pick (W, M, U, K, (Scope_Unit, Scope)) else Nothing);
      Part_Lists.Append (Parts, (K, M, Sym, Nothing, False));
      while V (U, At_Token + 1) = Dot
              or else (not Is_Plain
                         and then V (U, At_Token + 1) = Open_Paren
                         and then V (U, Close (U, At_Token + 1) + 1) = Dot)
      loop
         if V (U, At_Token + 1) = Open_Paren then
            Skipped_Lists.Append (Skipped, (At_Token + 1, Close (U, At_Token + 1), Sym));
            At_Token := Close (U, At_Token + 1);
         end if;
         N := At_Token + 2;
         exit when Kind (U, N) not in Identifier | Text;
         At_Token := N;
         if Sym /= Nothing then
            From := Sym;
            M := (if Is_Symbol (From) then Member (W, From, Value (U, N)) else One (Opaque));
            Sym := (if Is_Declared (M) then Pick (W, M, U, N, (Scope_Unit, Scope), From) else Nothing);
            Part_Lists.Append (Parts, (N, M, Sym, From, True));
            exit when not Is_Declared (M);
         end if;
      end loop;
      return (Sym, At_Token);
   end Read_Name;

   function Name_At
     (W          : in out World;
      U          : Unit_Access;
      K          : Integer;
      Scope      : Integer;
      Scope_Unit : Unit_Access;
      Is_Plain   : Boolean := False)
      return Name_End
   is
      First_Part    : constant Natural := Parts.Count;
      First_Skipped : constant Natural := Skipped.Count;
   begin
      return R : constant Name_End := Read_Name (W, U, K, Scope, Scope_Unit, Is_Plain) do
         Parts.Count := First_Part;
         Skipped.Count := First_Skipped;
      end return;
   end Name_At;

   function Name_At (W : in out World; U : Unit_Access; K : Integer) return Name_End is
     (Name_At (W, U, K, Scope_At (U, K), U));

   procedure Read_Parts
     (W : in out World; U : Unit_Access; K, Scope : Integer; Is_Plain : Boolean; Result : out Name_End)
   is
   begin
      Result := Read_Name (W, U, K, Scope, U, Is_Plain);
   end Read_Parts;

   -----------------
   --  Suggestions --
   -----------------

   --  The components of type T and of the types it is made from
   procedure Append_Components (W : in out World; T : Ref; Into : in out Ref_Lists.List) is
      First : constant Natural := Lineage.Count;
      M     : Ref;
   begin
      Append_Lineage (W, T);
      for I in First .. Lineage.Count - 1 loop
         M := (Lineage.Data (I).U, First_In (Lineage.Data (I).U, Members_Of (Lineage.Data (I))));
         while M.S /= None loop
            Ref_Lists.Append (Into, M);
            Next (M);
         end loop;
      end loop;
      Lineage.Count := First;
   end Append_Components;

   --  Find_Members, into any list
   procedure Append_Members (W : in out World; R : Ref; Into : in out Ref_Lists.List) is
      F : constant Ref := Follow (W, R);
      M : Ref;
   begin
      if not Is_Symbol (F) then
         return;
      end if;
      if Sym (F).Kind in Package_Symbol | Task_Symbol | Protected_Symbol then
         M := (F.U, First_In (F.U, Members_Of (F)));
         while M.S /= None loop
            if not Sym (M).Is_Private then
               Ref_Lists.Append (Into, M);
            end if;
            Next (M);
         end loop;
         if Is_Kind (F, Package_Symbol) and then Is_Main (F) and then not Sym (R).Is_Instance then
            for I in 0 .. W.Specs.Count - 1 loop
               if Parent (W.Specs.Data (I).Name) = F.U.Name then
                  Ref_Lists.Append (Into, Main (W.Specs.Data (I)));
               end if;
            end loop;
         end if;
      else
         Append_Components (W, Type_Of (W, F), Into);
      end if;
   end Append_Members;

   procedure Find_Members (W : in out World; R : Ref) is
   begin
      Append_Members (W, R, Found);
   end Find_Members;

   --  Names usable at token K, innermost first
   procedure Find_Visible (W : in out World; U : Unit_Access; K : Integer) is
      Scope : constant Scope_Ref := (U, Scope_At (U, Integer'Min (K, Size (U) - 1)));
      First : constant Natural := Chains.Count;
      Used  : constant Natural := Packages.Count;
      Seen  : Maps.Map;

      procedure Add (R : Ref) is
      begin
         if not Is_In (Seen, Sym (R).Lower) then
            Maps.Set (Seen, Maps.Key (Sym (R).Lower), 1);
            Ref_Lists.Append (Found, R);
         end if;
      end Add;

      R    : Ref;
      Last : Natural;
      List : Segment;
      P    : Unit_Access;
   begin
      Append_Chain (W, Scope);
      for I in First .. Chains.Count - 1 loop
         R := (Chains.Data (I).U, First_In (Chains.Data (I).U, Chains.Data (I).S));
         while R.S /= None loop
            Add (R);
            Next (R);
         end loop;
      end loop;
      Chains.Count := First;
      Append_Used (W, Scope, U);
      for I in Used .. Packages.Count - 1 loop
         Last := Packages.Count;
         Append_Members (W, Packages.Data (I), Packages);
         for J in Last .. Packages.Count - 1 loop
            Add (Packages.Data (J));
         end loop;
         Packages.Count := Last;
      end loop;
      Packages.Count := Used;
      List := Withed (W, U);
      for I in List.First .. List.Last - 1 loop
         P := Spec (W, First_Part (W.Withed_Names.Data (I)));
         if P /= null then
            Add (Main (P));
         end if;
      end loop;
      Maps.Clear (Seen);
   end Find_Visible;

   -------------
   --  Resolve --
   -------------

   procedure Report
     (U         : Unit_Access;
      Tok       : Integer;
      Code      : Codes;
      Message   : String;
      Unit_Name : String := "";
      From      : Integer := None;
      Owner     : Ref := Nothing;
      Near      : Segment := (0, 0))
   is
   begin
      Problem_Lists.Append
        (Problems,
         ((if From = None then Tok else From),
          Tok,
          Code,
          To_Unbounded_String (Message),
          To_Unbounded_String (Unit_Name),
          Owner,
          Near,
          others => <>));
      pragma Assert (Tok < Size (U));
   end Report;

   --  Finds out for the literals that several types have which one is meant, and changes Refs. Part of Resolve
   procedure Settle_Literals (W : in out World; U : Unit_Access) is separate;

   --  Static bounds of an integer type, when they are plain literals: `range 1 .. 10` at the end of the definition of R
   --  or of a type it comes from. If the subtype's own range is an expression, that of its parent counts, which is only
   --  wider. A bound that is no integer literal is Not_A_Number. Eight steps, because texts may define in circles.
   procedure Find_Bounds (W : in out World; R : Ref; Low, High : out Numerals.Number) is
      T    : Ref := R;
      D    : Token_Range;
      Last : Integer;
   begin
      Low := Numerals.Not_A_Number;
      High := Numerals.Not_A_Number;
      for I in 1 .. 8 loop
         exit when T = Nothing or else not Is_Set (Sym (T).Definition);
         D := Sym (T).Definition;
         Last := D.Last - 1;
         while Last >= D.First and then V (T.U, Last) /= K_Range loop
            Last := Last - 1;
         end loop;
         if Last >= D.First and then D.Last = Last + 4 and then V (T.U, Last + 2) = Dots then
            Low := Numerals.Value (Image (T.U, Last + 1));
            High := Numerals.Value (Image (T.U, Last + 3));
            return;
         end if;
         exit when not Sym (T).Is_Subtype and then V (T.U, D.First) /= K_New;
         T := Type_At (W, D, T.U);
      end loop;
   end Find_Bounds;

   --  Is the expression A .. B - 1 a literal outside the bounds of Formal's type?
   procedure Check_Literal (W : in out World; U : Unit_Access; Formal : Ref; A, B : Integer) is
      use type Numerals.Number;
      T            : Ref;
      Low, High, N : Numerals.Number;
   begin
      if B - A /= 1 or else Kind (U, A) /= Number then
         return;
      end if;
      T := Type_Of (W, Formal);
      Find_Bounds (W, T, Low, High);
      N := Numerals.Value (Image (U, A));
      if Numerals.Is_Finite (Low)
           and then Numerals.Is_Finite (High)
           and then N /= Numerals.Not_A_Number
           and then (N < Low or else N > High)
      then
         Report (U, A, Out_Of_Range, Image (U, A) & " is not in " & Image (T.U, Sym (T).Tok));
         Problems.Data (Problems.Count - 1).Low := Low;
         Problems.Data (Problems.Count - 1).High := High;
      end if;
   end Check_Literal;

   --  First what is known without a look up in scopes: Read_Withs, Read_Declarations and Read_Layouts give their tokens
   --  a meaning, and Mark_Tokens finds those that are no names to look up. Then Walk goes through all tokens once and
   --  reads what is left. Since there is no expression tree, it keeps a stack of open parentheses with what each
   --  belongs to, to know what the names in `(Name => ...)` are selected from.
   --  For example `Show (Point => (X => 1), Size => 2)`, where Point is of a record type Place:
   --    Show    is read as a name and becomes Pending, since a parenthesis follows;
   --    (       opens a frame with Show as its Callee;
   --    Point   is a choice in that frame, so a parameter of Show; its type Place becomes Expected;
   --    (       has no Pending, so its frame has no Callee and is an aggregate of the type Expected;
   --    X       is a choice in that frame, so a component of Place;
   --    )       closes the inner frame, and Size is again looked for among the parameters of Show.
   procedure Resolve (W : in out World; U : Unit_Access) is
      Count : constant Natural := Size (U);

      type Marks is record
         Is_Silent  : Boolean := False;  --  aspects and pragmas: resolve, but do not complain
         Is_Skipped : Boolean := False;  --  no name to look up: that of an aspect, attribute or pragma, or done already
      end record;
      package Mark_Lists is new Growing (Marks);
      Mark : Mark_Lists.List;

      procedure Skip (K : Integer) is
      begin
         if K in 0 .. Count - 1 then
            Mark.Data (K).Is_Skipped := True;
         end if;
      end Skip;

      --  Token K means R. A later meaning replaces the first one, but K keeps its place in Order.
      procedure Set (K : Integer; R : Ref) is
      begin
         if Refs.Data (K) = Nothing then
            Number_Lists.Append (Order, K);
         end if;
         Refs.Data (K) := R;
      end Set;

      procedure Know (K : Integer) is
      begin
         Known.Data (K) := 1;
      end Know;

      --  Pragmas, attributes and aspect specifications. A "with" begins the latter unless it is a with clause, a formal
      --  of a generic, or `with private`, `with record`, or part of an expression; its aspects are the names ahead of
      --  => at depth 0.
      procedure Mark_Tokens is
         Is_With  : Boolean;
         Depth    : Integer;
         Is_Start : Boolean;

         --  raise E with ..., (Parent with ...), but not (X : T with Aspect): goes back to the parenthesis around it,
         --  and a colon or semicolon on the way says that this one holds declarations.
         function Is_In_Expression (With_At : Integer) return Boolean is
            K : Integer := With_At - 1;
            D : Natural := 0;
         begin
            while Kind (U, K) = Identifier or else V (U, K) = Dot loop
               K := K - 1;
            end loop;
            if V (U, K) = K_Raise then
               return True;
            end if;
            K := With_At - 1;
            while K >= 0 loop
               case V (U, K) is
                  when Close_Paren =>
                     D := D + 1;
                  when Open_Paren =>
                     if D = 0 then
                        return True;
                     end if;
                     D := D - 1;
                  when Colon | Semicolon =>
                     exit when D = 0;
                  when others =>
                     null;
               end case;
               K := K - 1;
            end loop;
            return False;
         end Is_In_Expression;
      begin
         for K in 0 .. Count - 1 loop
            if V (U, K) = K_Pragma then
               for I in K .. Count - 1 loop
                  exit when V (U, I) = Semicolon;
                  Mark.Data (I).Is_Silent := True;
               end loop;
               Skip (K + 1);
            end if;
            Is_With :=
              Is_Keyword (U.Tree.Source, K, K_With)
                and then K > 0
                and then V (U, K - 1) not in Semicolon | K_Generic
                and then V (U, K + 1) not in K_Package | K_Procedure | K_Function | K_Private | K_Record
                and then (for all I in 0 .. U.D.Withs.Count - 1 =>
                            K not in U.Tree.Items.Data (U.D.Withs.Data (I).Of_What).A
                              .. U.D.Withs.Data (I).Tokens.Last)
                and then not Is_In_Expression (K);
            if Is_With then
               Depth := 0;
               Is_Start := True;
               for I in K + 1 .. Count - 1 loop
                  if V (U, I) = Open_Paren then
                     Depth := Depth + 1;
                  elsif V (U, I) = Close_Paren then
                     Depth := Depth - 1;
                     exit when Depth < 0;
                  end if;
                  exit when Depth = 0 and then (V (U, I) = Semicolon or else Is_Keyword (U.Tree.Source, I, K_Is));
                  Mark.Data (I).Is_Silent := True;
                  if Is_Start and then Depth = 0 then
                     Skip (I);
                  end if;
                  Is_Start := Depth = 0 and then V (U, I) = Comma;
                  if V (U, I) = Tick then
                     Skip (I + 1);
                  end if;
               end loop;
            end if;
            if V (U, K) = Tick and then V (U, K + 1) /= Open_Paren then
               Skip (K + 1);
            end if;
         end loop;
      end Mark_Tokens;

      --  A.B.C at token K: A and A.B, and the whole name if Is_Full, mean units.
      procedure Set_Units (N : Name; K : Integer; Is_Full : Boolean) is
         Text : constant String := Image (N);
         I    : Natural := 0;
         P    : Unit_Access;
      begin
         for C in 1 .. Text'Last + 1 loop
            if C > Text'Last or else Text (C) = '.' then
               exit when C > Text'Last and then not Is_Full;
               P := Spec (W, Name_Of (Text (1 .. C - 1)));
               if P /= null and then K + I < Count then
                  Set (K + I, Main (P));
               end if;
               if not Is_Full then
                  Skip (K + I);
               end if;
               I := I + 2;
            end if;
         end loop;
      end Set_Units;

      procedure Read_Withs is
         R : Token_Range;
      begin
         for I in 0 .. U.D.Withs.Count - 1 loop
            R := U.D.Withs.Data (I).Tokens;
            declare
               Full  : constant String := Joined (U.Tree.Source, R.First, R.Last);
               N     : constant Name := Name_Of (Unicode_Text.Lower (Full));
               Dot   : constant Natural := Ada.Strings.Fixed.Index (Full, ".");
               First : constant Name :=
                 Name_Of (Unicode_Text.Lower (if Dot = 0 then Full else Full (Full'First .. Dot - 1)));

               function Is_Absent (N : Name) return Boolean is
                 (for some I in 0 .. W.Absent_Units.Count - 1 => W.Absent_Units.Data (I) = N);
            begin
               if Spec (W, N) /= null then
                  Set_Units (N, R.First, Is_Full => True);
               elsif not Is_In (Predefined_Set, First) and then not Is_Absent (N) and then not Is_Absent (First) then
                  Report
                    (U,
                     R.Last - 1,
                     No_Unit,
                     "no package """ & Full & """ in this project or its crates",
                     Unit_Name => Full,
                     From => R.First);
               end if;
            end;
            for K in R.First .. R.Last - 1 loop
               Skip (K);
            end loop;
         end loop;
      end Read_Withs;

      procedure Read_Declarations is
         I : Item;
      begin
         for S in 0 .. U.D.Symbols.Count - 1 loop
            Set (U.D.Symbols.Data (S).Tok, (U, S));
         end loop;
         for E in 0 .. U.D.Ends.Count - 1 loop
            Set (U.D.Ends.Data (E).Tokens.First, (U, U.D.Ends.Data (E).Of_What));
         end loop;
         if U.D.Main_Item /= None then  --  package A.B is ... end A.B;
            I := U.Tree.Items.Data (U.D.Main_Item);
            if Is_Set (I.Name) then
               Set_Units (U.Name, I.Name.First, Is_Full => False);
               if I.Kind /= Type_Decl
                    and then I.Last_Part /= 0
                    and then Is_Set (U.Tree.Parts.Data (I.Last_Part).End_Name)
               then
                  Set_Units (U.Name, U.Tree.Parts.Data (I.Last_Part).End_Name.First, Is_Full => False);
               end if;
            end if;
         end if;
      end Read_Declarations;

      --  What an open parenthesis belongs to
      type Callees is record
         Sym    : Ref;
         Tok    : Integer := None;  --  its name
         Is_New : Boolean := False;  --  that is being instantiated
         Open   : Integer := None;  --  the parenthesis, if there is an index ahead of it
      end record;

      --  An open parenthesis
      type Frame is record
         Callee   : Ref;  --  of a call or instance; opaque for an index, and if it is not known
         Name     : Callees;  --  the same with its place; without Tok for an index inside a name
         Of_Type  : Ref;  --  of an aggregate, if there is no callee
         Argument : Natural := 0;  --  which one the walk is in, from 0 on
      end record;
      package Frame_Lists is new Growing (Frame);
      Frames   : Frame_Lists.List;
      Bottom   : Natural := 0;  --  frames below are those of an outer walk
      Pending  : Callees;  --  what the next open parenthesis belongs to
      Family   : Callees;  --  the same for the parenthesis at Family.Open
      Expected : Ref;  --  type expected by an aggregate that starts here

      --  The type expected at token K, where an argument in F begins. Nothing for a named one: Read_Choice knows
      --  better. In an aggregate only `((` counts, for an aggregate that is itself in parentheses.
      function Argument_Type (F : Frame; K : Integer) return Ref is
      begin
         if F.Callee /= Nothing then
            return
              (if Is_Opaque (F.Callee)
                    or else Sym (F.Callee).Is_Instance
                    or else Is_Kind (F.Callee, Package_Symbol)
                    or else V (U, K + 1) = Arrow
                    or else F.Argument >= Sym (F.Callee).Parameters
               then Nothing
               else Type_Of (W, Parameter_Of (F.Callee, F.Argument)));
         end if;
         return (if F.Argument = 0 and then V (U, K) = Open_Paren then F.Of_Type else Nothing);
      end Argument_Type;

      --  Is the bar ahead of token K one between the choices of `when A | B =>` or `X in A | B`, not of an aggregate?
      function Is_In_When (K : Integer) return Boolean is
      begin
         for I in reverse 1 .. K - 1 loop
            case V (U, I) is
               when K_When | K_In =>
                  return True;
               when Open_Paren | Semicolon | Comma =>
                  return False;
               when others =>
                  null;
            end case;
         end loop;
         return False;
      end Is_In_When;

      --  What the names in `(Name => ...)` can be: formals of a generic or parameters. For components of an aggregate
      --  see Component_Of.
      type Choice_Set is record
         U             : Unit_Access;  --  null: it is not known

         --  The symbols of Scope, or the parameters of Of_Subprogram
         Scope         : Integer := None;
         Of_Subprogram : Ref;
      end record;

      --  `new G (...)` has the formals of G, a call of an instance the parameters of the generic subprogram.
      function Names_In (F : Frame) return Choice_Set is
         R : Ref;
      begin
         if not Is_Symbol (F.Callee) then
            return (others => <>);
         end if;
         R := Follow (W, F.Callee);
         if Is_Symbol (R) and then Sym (R).Formals /= None and then F.Name.Is_New then
            return (R.U, Sym (R).Formals, Nothing);
         elsif Is_Symbol (R) and then Sym (F.Callee).Is_Instance and then Sym (R).Has_Profile then
            return (R.U, None, R);
         end if;
         return (if Sym (F.Callee).Has_Profile then (F.Callee.U, None, F.Callee) else (others => <>));
      end Names_In;

      function Find (C : Choice_Set; N : Name) return Ref is
         S : Integer;
      begin
         if C.U = null then
            return Nothing;
         elsif C.Scope = None then
            return Parameter_Named (C.Of_Subprogram, N);
         end if;
         S := First_Of (C.U, C.Scope, N);
         return (if S = None then Nothing else (C.U, S));
      end Find;

      --  All names of C, for Near of a problem
      function Listed (C : Choice_Set) return Segment is
         Start : constant Natural := Found.Count;
         R     : Ref;
      begin
         if C.U /= null then
            if C.Scope = None then
               for I in 0 .. Sym (C.Of_Subprogram).Parameters - 1 loop
                  Ref_Lists.Append (Found, Parameter_Of (C.Of_Subprogram, I));
               end loop;
            else
               R := (C.U, First_In (C.U, C.Scope));
               while R.S /= None loop
                  Ref_Lists.Append (Found, R);
                  Next (R);
               end loop;
            end if;
         end if;
         return (Start, Found.Count);
      end Listed;

      --  The first name is not declared: perhaps it is that of a unit.
      procedure Report_Undefined (K, Last : Integer) is
         N     : constant Name := Value (U, K);
         Lib   : Unit_Access;  --  the first one of this name or below it
         Best  : Unit_Access;
         Full  : Name := Nameless;
         Start : Natural;
      begin
         for I in 0 .. W.Specs.Count - 1 loop
            if W.Specs.Data (I).Name = N or else Is_Below (W.Specs.Data (I).Name, N) then
               Lib := W.Specs.Data (I);
               exit;
            end if;
         end loop;
         if Lib /= null and then V (U, K + 1) = Dot then
            for I in K .. Last loop
               exit when Kind (U, I) /= Identifier and then V (U, I) /= Dot;
               if V (U, I) /= Dot then
                  Full := (if Full = Nameless then Value (U, I) else Child (Full, Value (U, I)));
                  Best := (if Spec (W, Full) = null then Best else Spec (W, Full));
               end if;
            end loop;
            Report
              (U,
               K,
               Missing_With,
               """" & (if Best = null then Image (U, K) else Full_Name (Best)) & """ needs a with clause",
               Unit_Name => Full_Name (if Best = null then Lib else Best));
         elsif Is_In (Predefined_Set, N) then
            Report
              (U,
               K,
               Missing_With,
               """" & Image (U, K) & """ needs a with clause",
               Unit_Name => Joined (U.Tree.Source, K, Integer'Min (K + 3, Count)));
         else
            Start := Found.Count;
            Find_Visible (W, U, K);
            Report (U, K, Undefined, """" & Image (U, K) & """ is undefined", Near => (Start, Found.Count));
         end if;
      end Report_Undefined;

      procedure Report_Member (P : Part) is
         Start : constant Natural := Found.Count;
      begin
         if Kind (U, P.Tok) = Text then
            Know (P.Tok);  --  Data."+": operators of a type are not declared anywhere
            return;
         end if;
         if Is_Kind (P.From, Type_Symbol) then  --  see Read_Layouts
            Append_Components (W, P.From, Found);
         else
            Find_Members (W, P.From);
         end if;
         Report
           (U,
            P.Tok,
            No_Member,
            """" & Image (U, P.Tok) & """ is not declared in """ & Image (P.From.U, Sym (P.From).Tok) & """",
            Owner => P.From,
            Near => (Start, Found.Count));
      end Report_Member;

      --  for T use record A at 0 range 0 .. 7; ...
      --  A is a component of T, whatever A means in the scope around it. So Walk must not look it up, also if T has no
      --  such component. That is reported only if some components are known.
      procedure Read_Layouts is
         P, C    : Natural;
         K       : Integer;
         A, T, R : Ref;

         --  Has T components that are known?
         function Has_Components (T : Ref) return Boolean is
            B : constant Ref := Base_Type (W, T);
         begin
            return Is_Symbol (B) and then First_In (B.U, Members_Of (B)) /= None;
         end Has_Components;
      begin
         for I in 1 .. U.Tree.Items.Count - 1 loop
            P := (if U.Tree.Items.Data (I).Kind = Rep then U.Tree.Items.Data (I).Parts else 0);
            while P /= 0 loop
               C := (if U.Tree.Parts.Data (P).Is_List then U.Tree.Parts.Data (P).First else 0);
               if C /= 0 then
                  A := Name_At (W, U, U.Tree.Items.Data (I).A + 1).Last;
                  T := (if Is_Kind (A, Type_Symbol) then A else Nothing);
               end if;
               while C /= 0 loop
                  K := U.Tree.Items.Data (C).A;
                  if U.Tree.Items.Data (C).Kind = Plain and then Kind (U, K) = Identifier then
                     R := Component_Of (W, T, Value (U, K));
                     if R /= Nothing then
                        Set (K, R);
                     else
                        Skip (K);
                        if Has_Components (T) then
                           Report_Member ((K, Undeclared, Nothing, T, True));
                        end if;
                     end if;
                  end if;
                  C := U.Tree.Items.Data (C).Next;
               end loop;
               P := U.Tree.Parts.Data (P).Next;
            end loop;
         end loop;
      end Read_Layouts;

      --  Literals among the arguments of a call. If one is out of range and another subprogram can be meant, the call
      --  is Unsure and nothing is reported.
      procedure Check_Arguments (K : Integer; Callee : Ref) is
         Open  : Integer := Name_At (W, U, K).Tok + 1;
         First : constant Natural := Arguments.Count;
         Known : constant Natural := Problems.Count;
         A     : Argument;
         P     : Ref;
      begin
         if Is_Family (Callee) and then V (U, Open) = Open_Paren then
            Open := Close (U, Open) + 1;
         end if;
         if not Is_Kind (Callee, Subprogram_Symbol)
              or else not Sym (Callee).Has_Profile
              or else V (U, Open) /= Open_Paren
              or else V (U, K - 1) = K_New  --  those are for the formals
         then
            return;
         end if;
         Append_Arguments (U, Open);
         for I in First .. Arguments.Count - 1 loop
            A := Arguments.Data (I);
            P := (if A.Name = Nameless then Parameter_Of (Callee, I - First) else Parameter_Named (Callee, A.Name));
            if P /= Nothing then
               Check_Literal (W, U, P, Value_At (A), A.B);
            end if;
         end loop;
         Arguments.Count := First;
         if Problems.Count > Known and then Has_Other (W, U, K, Callee) then
            Problems.Count := Known;
            Token_Lists.Append (Unsure, (U, K));
         end if;
      end Check_Arguments;

      procedure Walk (From, To : Integer);

      --  The name that starts at token K; K becomes the last token that is done
      --  Gives its parts a meaning and reports the first one that is not declared. What follows the name decides what
      --  the walk expects next: T'( an aggregate of T, F ( arguments of F, X := a value of X's type.
      procedure Read_Name_At (K : in out Integer) is
         First_Part    : constant Natural := Parts.Count;
         First_Skipped : constant Natural := Skipped.Count;
         R             : Name_End;
         P             : Part;
         Bad           : Natural;
         Last          : Ref;
      begin
         Read_Parts (W, U, K, Scope_At (U, K), False, R);
         Bad := Parts.Count;
         for I in First_Part .. Parts.Count - 1 loop
            P := Parts.Data (I);
            if Is_Symbol (P.Sym) then
               Set (P.Tok, P.Sym);
            elsif Is_Opaque (P.Sym)
                    and then (P.Tok = K or else Is_Kind (P.From, Package_Symbol) or else Is_Opaque (P.From))
            then
               Know (P.Tok);
            end if;
            if Bad = Parts.Count and then not Is_Declared (P.Means) then
               Bad := I;
            end if;
         end loop;
         if Is_Opaque (Parts.Data (First_Part).Sym) then
            for I in K .. R.Tok loop
               Know (I);
            end loop;
         end if;
         if Bad < Parts.Count and then not Mark.Data (Parts.Data (Bad).Tok).Is_Silent then
            if Parts.Data (Bad).Tok = K then
               Report_Undefined (K, R.Tok);
            else
               Report_Member (Parts.Data (Bad));
            end if;
         else
            --  `with Machine.UART` does not make Machine.UART.Generic_Port visible.
            for I in First_Part + 1 .. Parts.Count - 1 loop
               P := Parts.Data (I);
               if Is_Main (P.Sym)
                    and then P.Sym.U.Has_Origin
                    and then not Mark.Data (P.Tok).Is_Silent
                    and then not Is_Withed (W, U, P.Sym.U.Name)
                    and then P.Sym.U.Name /= U.Name
               then
                  Report
                    (U,
                     P.Tok,
                     Missing_With,
                     """" & Full_Name (P.Sym.U) & """ needs a with clause",
                     Unit_Name => Full_Name (P.Sym.U));
                  exit;
               end if;
            end loop;
         end if;

         --  Table (I).Field: the index is an expression of its own.
         for I in First_Skipped .. Skipped.Count - 1 loop
            declare
               S            : constant Skipped_Range := Skipped.Data (I);
               Was_Expected : constant Ref := Expected;
               Was_Bottom   : constant Natural := Bottom;
               Was_Top      : constant Natural := Frames.Count;
            begin
               Bottom := Was_Top;
               Pending := (Sym => (if Is_Kind (S.Of_What, Subprogram_Symbol) then S.Of_What else Opaque), others => <>);
               Expected := Nothing;
               Walk (S.Open, S.Close + 1);
               Frames.Count := Was_Top;
               Bottom := Was_Bottom;
               Pending := (others => <>);
               Expected := Was_Expected;
            end;
         end loop;
         Parts.Count := First_Part;
         Skipped.Count := First_Skipped;

         Last := R.Last;
         while V (U, R.Tok + 1) = Tick and then Kind (U, R.Tok + 2) = Identifier loop
            R.Tok := R.Tok + 2;
            Last := Nothing;
         end loop;
         if V (U, R.Tok + 1) = Tick and then V (U, R.Tok + 2) = Open_Paren then
            Expected := (if Is_Kind (Last, Type_Symbol) then Last else Nothing);
            K := R.Tok + 1;
            return;
         end if;
         if V (U, R.Tok + 1) = Open_Paren then
            Pending :=
              (Sym    =>
                 (if Is_Symbol (Last)
                       and then (Sym (Last).Kind in Subprogram_Symbol | Package_Symbol or else Sym (Last).Is_Generic)
                  then Last
                  else Opaque),
               Tok    => K,
               Is_New => V (U, K - 1) = K_New,
               others => <>);
            if Is_Family (Last) and then V (U, Close (U, R.Tok + 1) + 1) = Open_Paren then
               Family := (Pending with delta Open => Close (U, R.Tok + 1) + 1);
               Pending := (Sym => Opaque, others => <>);
            end if;
         end if;
         if V (U, R.Tok + 1) = Assign then
            Expected := (if Is_Kind (Last, Type_Symbol) then Last else Type_Of (W, Last));
         end if;
         if Last /= Nothing then
            Check_Arguments (K, Last);
         end if;
         K := R.Tok;
      end Read_Name_At;

      --  `(Name => ...` and `| Name`: a parameter, a formal or a component
      --  In an aggregate it may also be the index of an array. So what is no component is looked up, but only a
      --  literal, type or constant is taken as its meaning, and nothing is reported.
      --  In a call nothing is reported either if another subprogram can be meant; the call is Unsure then.
      procedure Read_Choice (F : Frame; K : Integer) is
         C : constant Choice_Set := Names_In (F);
         P : constant Ref :=
           (if F.Callee = Nothing then Component_Of (W, F.Of_Type, Value (U, K)) else Find (C, Value (U, K)));
         M : Meanings;
         L : Segment;
      begin
         if P /= Nothing then
            Set (K, P);
            Expected := (if Is_Set (Sym (P).Subtype_Mark) then Type_Of (W, P) else Nothing);
            return;
         end if;
         if F.Callee /= Nothing then
            L := Listed (C);
            if L.First < L.Last and then F.Name.Tok /= None and then Has_Other (W, U, F.Name.Tok, F.Callee) then
               Token_Lists.Append (Unsure, (U, F.Name.Tok));
            elsif L.First < L.Last and then not Mark.Data (K).Is_Silent and then not Is_Opaque (F.Callee) then
               Report
                 (U,
                  K,
                  No_Param,
                  """" & Image (F.Callee.U, Sym (F.Callee).Tok) & """ has no parameter """ & Image (U, K) & """",
                  Near => L);
            else
               Know (K);  --  belongs to the callee; unknown callee, unknown name
            end if;
            return;
         end if;
         M := Look_Up (W, Value (U, K), Scope_At (U, K), U, U);
         if Is_Symbol (M.First)
              and then (Sym (M.First).Kind in Literal | Type_Symbol
                          or else (Is_Kind (M.First, Object) and then Sym (M.First).Is_Constant))
         then
            Set (K, M.First);
         end if;
      end Read_Choice;

      --  A parenthesis behind return or is, without a callee, holds the result of the function around it.
      --  An entry of a family has two in a row, E (Index) (Arguments). Read_Name_At sees both and gives Pending to the
      --  first; Family is kept for the second.
      procedure Open_Frame (K : Integer) is
         S : Integer;
      begin
         if K = Family.Open then
            Pending := Family;
         end if;
         if Pending.Sym = Nothing and then V (U, K - 1) in K_Return | K_Is then
            S := Scope_At (U, K);
            while S /= None and then not Is_Kind (Owner_Of ((U, S)), Subprogram_Symbol) loop
               S := U.D.Scopes.Data (S).Parent;
            end loop;
            if S /= None and then Is_Set (Sym (Owner_Of ((U, S))).Subtype_Mark) then
               Expected := Type_Of (W, Owner_Of ((U, S)));
            end if;
         end if;
         Frame_Lists.Append
           (Frames, (Pending.Sym, Pending, (if Pending.Sym = Nothing then Expected else Nothing), 0));
         Pending := (others => <>);
         Expected := Argument_Type (Frames.Data (Frames.Count - 1), K + 1);
      end Open_Frame;

      --  Tokens From .. To - 1. Read_Name_At calls it for the parentheses inside a name; Bottom keeps such an inner
      --  walk from closing the frames of the outer one.
      --  A name ahead of => or | is a choice if it follows a parenthesis, comma or bar, `with` as in
      --  `(Parent with Component => ...)`, or `with delta`.
      procedure Walk (From, To : Integer) is
         K        : Integer := From;
         Top      : Integer;
         Is_Delta : Boolean;
         T        : Ref;
      begin
         while K < To loop
            Top := Frames.Count - 1;
            case V (U, K) is
               when Open_Paren =>
                  Open_Frame (K);
               when Close_Paren =>
                  if Frames.Count > Bottom then
                     Frames.Count := Top;
                  end if;
                  Expected := Nothing;
               when Semicolon =>
                  Frames.Count := Bottom;
                  Pending := (others => <>);
                  Expected := Nothing;
               when others =>
                  if V (U, K) = Comma and then Frames.Count > Bottom then
                     Frames.Data (Top).Argument := Frames.Data (Top).Argument + 1;
                     Expected := Argument_Type (Frames.Data (Top), K + 1);
                  elsif Kind (U, K) /= Identifier then
                     null;
                  elsif Refs.Data (K) /= Nothing then
                     if Is_Set (Sym (Refs.Data (K)).Subtype_Mark) and then V (U, K + 1) = Colon then
                        Expected := Type_Of (W, Refs.Data (K));
                     end if;
                  elsif Mark.Data (K).Is_Skipped or else V (U, K - 1) = Dot then
                     null;  --  a selected name is handled with its prefix
                  else
                     --  (X with delta Component => ...)
                     Is_Delta := V (U, K - 1) = K_Delta and then V (U, K - 2) = K_With;
                     if Frames.Count > Bottom and then Is_Delta and then Frames.Data (Top).Callee = Nothing then
                        T := (if K >= 3 then Type_Of (W, Refs.Data (K - 3)) else Nothing);
                        if T /= Nothing then
                           Frames.Data (Top).Of_Type := T;
                        end if;
                     end if;
                     if Frames.Count > Bottom
                          and then (Is_Delta or else V (U, K - 1) in Open_Paren | Comma | Bar | K_With)
                          and then V (U, K + 1) in Arrow | Bar
                          and then not (V (U, K - 1) = Bar and then Is_In_When (K))
                     then
                        Read_Choice (Frames.Data (Top), K);
                     else
                        Read_Name_At (K);
                     end if;
                  end if;
            end case;
            K := K + 1;
         end loop;
      end Walk;

   begin
      for K in 0 .. Count - 1 loop
         Mark_Lists.Append (Mark, (others => <>));
         Ref_Lists.Append (Refs, Nothing);
         Number_Lists.Append (Known, 0);
      end loop;
      Mark_Tokens;
      Read_Withs;
      Read_Declarations;
      Read_Layouts;
      Walk (0, Count);
      for S in 0 .. U.D.Symbols.Count - 1 loop
         if Is_Set (U.D.Symbols.Data (S).Init) and then Is_Set (U.D.Symbols.Data (S).Subtype_Mark) then
            Check_Literal (W, U, (U, S), U.D.Symbols.Data (S).Init.First, U.D.Symbols.Data (S).Init.Last);
         end if;
      end loop;
      for K in 0 .. Count - 1 loop
         if Mark.Data (K).Is_Silent or else Mark.Data (K).Is_Skipped then
            Know (K);
         end if;
      end loop;
      Mark_Lists.Free (Mark);
      Frame_Lists.Free (Frames);
      Settle_Literals (W, U);
   end Resolve;

   procedure Reset is
   begin
      Ref_Lists.Clear (Found);
      Part_Lists.Clear (Parts);
      Skipped_Lists.Clear (Skipped);
      Token_Lists.Clear (Unsure);
      Problem_Lists.Clear (Problems);
      Ref_Lists.Clear (Refs);
      Number_Lists.Clear (Order);
      Number_Lists.Clear (Known);
      Scope_Lists.Clear (Chains);
      Ref_Lists.Clear (Packages);
      Choice_Lists.Clear (Choices);
      Operand_Lists.Clear (Operands);
      Nesting := 0;
      Ref_Lists.Clear (Rivals);
      Ref_Lists.Clear (Lineage);
      Is_Collecting := False;
      Ref_Lists.Clear (Renamings);
      Argument_Lists.Clear (Arguments);
   end Reset;

   procedure Drop_Marks (W : in out World) is
   begin
      for I in 0 .. W.Units.Count - 1 loop
         for K in 0 .. Size (W.Units.Data (I)) - 1 loop
            W.Units.Data (I).Flag.Data (K).Is_Busy := False;
            W.Units.Data (I).Flag.Data (K).Is_Deep := False;
         end loop;
         for S in 0 .. W.Units.Data (I).D.Symbols.Count - 1 loop
            W.Units.Data (I).D.Symbols.Data (S).Is_Followed := False;
         end loop;
      end loop;
   end Drop_Marks;

   --  Each word of List, separated by one blank, becomes a key of M
   procedure Add_Words (M : in out Maps.Map; List : String; Value : Integer := 1) is
      Start : Positive := List'First;
   begin
      for I in List'First .. List'Last + 1 loop
         if I > List'Last or else List (I) = ' ' then
            Maps.Set (M, Maps.Key (Name_Of (List (Start .. I - 1))), Value);
            Start := I + 1;
         end if;
      end loop;
   end Add_Words;

begin
   Add_Words (Standard_Set, Standard_Names);
   Add_Words (Predefined_Set, Predefined_Names);
   Add_Words
     (Inherited_Set,
      "shift_left shift_right shift_right_arithmetic rotate_left rotate_right to_c to_ada is_nul_terminated initialize "
        & "adjust finalize high_order_first low_order_first");
   Add_Words (Library_Set, "interfaces interfaces.c system ada.finalization");
   Add_Words (Type_Classes, "boolean", Classes'Pos (Truth));
   Add_Words (Type_Classes, "integer natural positive long_integer short_integer", Classes'Pos (Whole));
   Add_Words (Type_Classes, "float long_float duration", Classes'Pos (Real));
   Add_Words (Type_Classes, "string", Classes'Pos (Letters));
   Add_Words (Type_Classes, "character", Classes'Pos (Letter));
end Worlds;
