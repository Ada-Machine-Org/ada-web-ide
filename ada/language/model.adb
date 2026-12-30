--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Tokens;
use Tokens;

package body Model is

   Order : Number_Lists.List;  --  scopes, outer ones first; only used in Paint_Scopes

   --  Finds the closing parenthesis of each opening one
   procedure Match (T : Tree; Matching : in out Number_Lists.List) is
      Size : constant Natural := T.Source.List.Count;
      Top  : Integer := None;  --  a stack within Matching: each open one names the one around it until it is closed
      Up   : Integer;
   begin
      Number_Lists.Clear (Matching);
      for K in 0 .. Size - 1 loop
         Number_Lists.Append (Matching, K);
         case Word_At (T.Source, K) is
            when Open_Paren =>
               Matching.Data (K) := Top;
               Top := K;
            when Close_Paren =>
               if Top >= 0 then
                  Up := Matching.Data (Top);
                  Matching.Data (Top) := K;
                  Top := Up;
               end if;
            when others =>
               null;
         end case;
      end loop;
      while Top >= 0 loop
         Up := Matching.Data (Top);
         Matching.Data (Top) := Size - 1;
         Top := Up;
      end loop;
   end Match;

   procedure Declare_All (T : Tree; U : in out Declarations_Of_Unit) is
      Size : constant Natural := T.Source.List.Count;

      function V (K : Integer) return Words is (Word_At (T.Source, K)) with Inline;
      function Kind (K : Integer) return Kinds is (Kind_At (T.Source, K)) with Inline;

      --  What Declare_Item has to know besides the item; Formals it sets itself
      type Options is record
         Is_Library, Is_Private : Boolean := False;
         Formals                : Integer := None;
      end record;

      function New_Scope (Owner, Parent, A, B : Integer) return Integer is
      begin
         Scope_Lists.Append (U.Scopes, (Owner, Parent, A, B, others => <>));
         return U.Scopes.Count - 1;
      end New_Scope;

      --  Symbols are declared in a scope in the order in which they are made
      function New_Symbol (Form : Symbol; Tok, Into : Integer) return Integer is
         S : Symbol := Form;
      begin
         S.Tok := Integer'Min (Tok, Size - 1);
         S.Scope := Into;
         Symbol_Lists.Append (U.Symbols, S);
         return U.Symbols.Count - 1;
      end New_Symbol;

      function Close (K : Integer) return Integer is (if V (K) = Open_Paren then U.Matching.Data (K) else Size - 1);

      --  Outside parentheses; -1 if there is none
      function Find (A, B : Integer; W : Words) return Integer is
         K : Integer := A;
      begin
         while K < B loop
            if V (K) = W then
               return K;
            end if;
            K := (if V (K) = Open_Paren then Close (K) else K) + 1;
         end loop;
         return -1;
      end Find;

      --  `A, B : in out T := E` over tokens A .. B - 1, without the semicolon. The
      --  result is the number of names.
      function Declare_Objects (A, B : Integer; Into : Integer; Form : Symbol) return Natural is
         Names_End : Integer := A;
         X : Integer;
         Aspect, Limit, Assigned, Renamed, Type_End : Integer;
         Count : Natural := 0;
         S : Symbol := Form;
         Ignored : Integer;
         Is_Out, Is_Constant : Boolean := False;
      begin
         loop
            if Kind (Names_End) /= Identifier then
               return 0;
            end if;
            Count := Count + 1;
            exit when V (Names_End + 1) /= Comma;
            Names_End := Names_End + 2;
         end loop;
         if V (Names_End + 1) /= Colon then
            return 0;
         end if;
         X := Names_End + 2;
         Aspect := Find (X, B, K_With);
         Limit := (if Aspect < 0 then B else Aspect);
         S.Mode.First := X;
         while V (X) in K_In | K_Out | K_Constant | K_Aliased loop
            Is_Out := Is_Out or else V (X) = K_Out;
            Is_Constant := Is_Constant or else V (X) = K_Constant;
            X := X + 1;
         end loop;
         S.Mode.Last := X;
         S.Has_Mode := True;
         Assigned := Find (X, Limit, Assign);
         Renamed := Find (X, Limit, K_Renames);
         Type_End :=
           Integer'Min
             (Limit,
              Integer'Min ((if Assigned < 0 then Limit else Assigned), (if Renamed < 0 then Limit else Renamed)));
         S.Is_Constant := Form.Is_Constant or else Is_Constant or else (Form.Kind = Parameter and then not Is_Out);
         if V (X) = K_Exception then
            S.Kind := Exception_Symbol;
         elsif X < Type_End then
            S.Subtype_Mark := (X, Type_End);
         end if;
         if Assigned >= 0 then
            S.Init := (Assigned + 1, Limit);
         end if;
         for I in 0 .. Count - 1 loop
            Ignored := New_Symbol (S, A + 2 * I, Into);
         end loop;
         return Count;
      end Declare_Objects;

      --  ( ... ; ... ): the parameters are the symbols made by this call. Nothing else is declared meanwhile, which is
      --  why First_Parameter and Parameters can describe them.
      procedure Declare_Parameters (Open : Integer; Into : Integer; Form : Symbol) is
         Last    : constant Integer := Close (Open);
         From    : Integer := Open + 1;
         K       : Integer;
         Ignored : Natural;
      begin
         while From < Last loop
            K := Find (From, Last, Semicolon);
            if K < 0 then
               K := Last;
            end if;
            Ignored := Declare_Objects (From, K, Into, Form);
            From := K + 1;
         end loop;
      end Declare_Parameters;

      A_Parameter : constant Symbol := (Kind => Parameter, others => <>);

      procedure Read_Parameters (S, Open, Into : Integer) is
         First : constant Natural := U.Symbols.Count;
      begin
         Declare_Parameters (Open, Into, A_Parameter);
         U.Symbols.Data (S).First_Parameter := First;
         U.Symbols.Data (S).Parameters := U.Symbols.Count - First;
         for I in First .. U.Symbols.Count - 1 loop
            U.Symbols.Data (I).Owner := S;
            U.Symbols.Data (I).Index := I - First;
         end loop;
      end Read_Parameters;

      procedure Declare_Items (First : Natural; Into : Integer; O : Options := (others => <>));
      procedure Declare_Statements (First : Natural; Into : Integer);
      procedure Declare_Statement_Parts (Id : Positive; Into : Integer);

      --  The components of a record, those of its variants included
      procedure Declare_Components (I : Positive; S, Into : Integer) is
         P       : Natural := T.Items.Data (I).Parts;
         C       : Natural;
         Ignored : Natural;
      begin
         while P /= 0 loop
            if T.Parts.Data (P).Is_List then
               C := T.Parts.Data (P).First;
               while C /= 0 loop
                  case T.Items.Data (C).Kind is
                     when Variant =>
                        Declare_Components (C, S, Into);
                     when Plain =>
                        Ignored :=
                          Declare_Objects
                            (T.Items.Data (C).A,
                             T.Items.Data (C).B - 1,
                             Into,
                             (Kind => Component, Item => C, Owner => S, others => <>));
                     when others =>
                        null;
                  end case;
                  C := T.Items.Data (C).Next;
               end loop;
            end if;
            P := T.Parts.Data (P).Next;
         end loop;
      end Declare_Components;

      function List_Of (I : Positive; Role : Roles) return Natural is
         P : Natural := T.Items.Data (I).Parts;
      begin
         while P /= 0 loop
            if T.Parts.Data (P).Role = Role then
               return T.Parts.Data (P).First;
            end if;
            P := T.Parts.Data (P).Next;
         end loop;
         return 0;
      end List_Of;

      --  The name behind end, if there is one: of A.B.C only the last part, which is what S is called
      procedure Add_End (I : Positive; S : Integer) is
         E : constant Token_Range := T.Parts.Data (T.Items.Data (I).Last_Part).End_Name;
      begin
         if Is_Set (E) then
            Place_Lists.Append (U.Ends, (S, (E.Last - 1, E.Last), others => <>));
         end if;
      end Add_End;

      procedure Declare_Formal (I : Positive; Into : Integer) is
         F       : constant Item := T.Items.Data (I);
         K, E    : Integer;
         S       : Integer;
         Inner   : Integer;
         Ignored : Natural;
      begin
         if V (F.A) = K_Use then
            Place_Lists.Append (U.Uses, (Into, (F.A, F.B), others => <>));
         elsif V (F.A) = K_Type then
            K := Find (F.A, F.B, K_Is);
            S :=
              New_Symbol
                ((Kind       => Type_Symbol,
                  Item       => I,
                  Is_Formal  => True,
                  Definition => (if K < 0 then No_Range else (K + 1, F.B - 1)),
                  others     => <>),
                 F.A + 1,
                 Into);
         elsif V (F.A) = K_With then
            if V (F.A + 1) = K_Package then
               S :=
                 New_Symbol
                   ((Kind        => Package_Symbol,
                     Item        => I,
                     Is_Formal   => True,
                     Is_Instance => True,
                     Target      => Find (F.A, F.B, K_Is) + 2,
                     others      => <>),
                    F.A + 2,
                    Into);
               return;
            end if;
            S :=
              New_Symbol
                ((Kind        => Subprogram_Symbol,
                  Item        => I,
                  Is_Formal   => True,
                  Is_Function => V (F.A + 1) = K_Function,
                  Has_Profile => True,
                  Side        => In_Spec,
                  others      => <>),
                 F.A + 2,
                 Into);
            Inner := New_Scope (S, Into, F.A + 3, F.B);
            K := F.A + 3;
            if V (K) = Open_Paren then
               Read_Parameters (S, K, Inner);
               K := Close (K) + 1;
            end if;
            if V (K) = K_Return then
               E := K + 1;
               while E < Size and then Kind (E) /= Keyword and then V (E) /= Semicolon loop
                  E := E + 1;
               end loop;
               U.Symbols.Data (S).Subtype_Mark := (K + 1, E);
            end if;
         else
            Ignored :=
              Declare_Objects
                (F.A, F.B - 1, Into, (Kind => Object, Item => I, Is_Formal => True, Is_Constant => True, others => <>));
         end if;
      end Declare_Formal;

      --  Declares item Id in scope Outside, a library unit in no scope. Returns its symbol, the first one of several
      --  objects, or None if it declares nothing.
      function Declare_Item (Id : Positive; Outside : Integer; Given : Options) return Integer is
         I         : constant Item := T.Items.Data (Id);
         O         : Options := Given;
         Inner     : Integer := Outside;
         Into      : constant Integer := (if Given.Is_Library then None else Outside);
         Tok       : constant Integer := (if Is_Set (I.Name) then I.Name.Last - 1 else I.A);
         S         : Integer;
         Mine      : Integer;
         K, E, N   : Integer;
         Is_Record : constant Boolean := I.Kind = Type_Decl and then T.Parts.Data (I.Last_Part).Closes;

         function Common (Kind : Symbol_Kinds) return Symbol is
           ((Kind       => Kind,
             Item       => Id,
             Is_Private => O.Is_Private,
             Formals    => O.Formals,
             Is_Generic => I.Is_Generic,
             others     => <>));

         function Nested (Owner : Integer) return Integer is
         begin
            return R : constant Integer := New_Scope (Owner, Inner, I.A, I.B) do
               U.Symbols.Data (Owner).Inside := R;
            end return;
         end Nested;
      begin
         if I.Is_Generic then
            --  Formals are visible inside the unit and at the instantiation.
            O.Formals := New_Scope (None, Outside, I.Generic_At, I.B);
            declare
               F : Natural := List_Of (Id, Formals);
            begin
               while F /= 0 loop
                  Declare_Formal (F, O.Formals);
                  F := T.Items.Data (F).Next;
               end loop;
            end;
            U.Scopes.Data (O.Formals).Is_Around := O.Is_Library;
            U.Scopes.Data (O.Formals).Item := Id;
            Inner := O.Formals;
         end if;
         case I.Kind is
            when Package_Spec | Package_Body =>
               S :=
                 New_Symbol
                   ((Common (Package_Symbol) with delta Side => (if I.Kind = Package_Spec then In_Spec else In_Body)),
                    Tok,
                    Into);
               Mine := Nested (S);
               U.Symbols.Data (S).Has_Members := True;
               Declare_Items (List_Of (Id, Declarations), Mine);
               Declare_Items (List_Of (Id, Private_Part), Mine, (Is_Private => True, others => <>));
               Declare_Statement_Parts (Id, Mine);
               Add_End (Id, S);
               U.Symbols.Data (S).Has_Full := True;
               return S;
            when Instance | Renaming =>
               K := Find (I.A, I.B, K_Is);
               N := Find (I.A, I.B, K_Renames);
               if N >= 0 and then (K < 0 or else N < K) then
                  K := N;
               end if;
               S :=
                 New_Symbol
                   ((Common
                       (if V (I.What) = K_Package then Package_Symbol else Subprogram_Symbol) with delta Is_Instance =>
                       I.Kind = Instance,
                     Target => (if V (K) = K_Is then K + 2 else K + 1),
                     Is_Function => V (I.What) = K_Function,
                     Has_Profile => True,
                     Has_Full => True),
                    Tok,
                    Into);
               return S;

            --  A stub of a subprogram has a profile; one of another unit has only its name.
            when Subprogram | Subprogram_Body | Entry_Spec | Entry_Body | Stub =>
               if I.Kind = Stub and then V (I.What) not in K_Procedure | K_Function then
                  return
                    New_Symbol
                      ((Common
                          (case V (I.What) is
                             when K_Package => Package_Symbol,
                             when K_Task => Task_Symbol,
                             when others => Protected_Symbol) with delta Side => In_Body),
                       Tok,
                       Into);
               end if;
               N := (if Is_Set (I.Name) then Tok else I.A + 1);
               S :=
                 New_Symbol
                   ((Common (Subprogram_Symbol) with delta Is_Function => I.What >= 0 and then V (I.What) = K_Function,
                     Is_Entry => I.Kind in Entry_Spec | Entry_Body,
                     Side => (if I.Kind in Subprogram_Body | Entry_Body | Stub then In_Body else In_Spec),
                     Is_Complete => I.Is_Complete,
                     Has_Profile => True,
                     Has_Full => True),
                    N,
                    Into);
               Mine := Nested (S);
               K := N + 1;
               if I.Kind = Entry_Body and then V (K) = Open_Paren and then V (K + 1) = K_For then
                  if Kind (K + 2) = Identifier then
                     E :=
                       New_Symbol
                         ((Kind => Object, Is_Constant => True, Is_Loop => True, others => <>), K + 2, Mine);
                  end if;
                  K := Close (K) + 1;
               elsif I.Kind = Entry_Spec and then V (K) = Open_Paren and then V (Close (K) + 1) = Open_Paren then
                  --  Behind the index of a family. Without parameters behind it, the index is read as if it were some,
                  --  but has no names to declare.
                  K := Close (K) + 1;
               end if;
               if V (K) = Open_Paren then
                  Read_Parameters (S, K, Mine);
                  K := Close (K) + 1;
               end if;
               if V (K) = K_Return then
                  E := K + 1;
                  while E < I.B
                          and then not (Kind (E) = Keyword and then V (E) in K_Is | K_With | K_Renames)
                          and then V (E) /= Semicolon
                  loop
                     E := E + 1;
                  end loop;
                  U.Symbols.Data (S).Subtype_Mark := (K + 1, E);
               end if;
               U.Symbols.Data (S).Profile_End := K;
               U.Symbols.Data (S).Is_Abstract :=
                 I.Kind not in Subprogram_Body | Entry_Body and then Find (K, I.B, K_Abstract) >= 0;
               Declare_Items (List_Of (Id, Declarations), Mine);
               Declare_Statement_Parts (Id, Mine);
               Add_End (Id, S);
               return S;
            when Task_Unit | Protected_Unit | Task_Body | Protected_Body =>
               S :=
                 New_Symbol
                   ((Common
                       (if I.Kind in Task_Unit | Task_Body then Task_Symbol else Protected_Symbol) with delta Side =>
                       (if I.Kind in Task_Body | Protected_Body then In_Body else In_Spec)),
                    Tok,
                    Into);
               Mine := Nested (S);
               U.Symbols.Data (S).Has_Members := True;
               if V (Tok + 1) = Open_Paren then
                  Declare_Parameters (Tok + 1, Mine, A_Parameter);
               end if;
               Declare_Items (List_Of (Id, Declarations), Mine);
               Declare_Items (List_Of (Id, Private_Part), Mine, (Is_Private => True, others => <>));
               Declare_Statement_Parts (Id, Mine);
               Add_End (Id, S);
               return S;
            when Type_Decl | Subtype_Decl =>
               S := New_Symbol ((Common (Type_Symbol) with delta Is_Subtype => I.Kind = Subtype_Decl), I.A + 1, Into);
               Mine := Nested (S);
               K := I.A + 2;
               if V (K) = Open_Paren then
                  N := U.Symbols.Count;
                  Declare_Parameters (K, Mine, A_Parameter);
                  for D in N .. U.Symbols.Count - 1 loop
                     U.Symbols.Data (D).Kind := Component;
                  end loop;
                  K := Close (K) + 1;
               end if;
               if V (K) = K_Is then
                  U.Symbols.Data (S).Definition :=
                    (K + 1, (if Is_Record then T.Parts.Data (I.Parts).Line.Last else I.B - 1));
                  if V (K + 1) = Open_Paren and then I.Kind = Type_Decl then
                     E := Close (K + 1);
                     N := K + 2;
                     while N < E loop
                        if Kind (N) in Identifier | Char then
                           declare
                              Ignored : constant Integer :=
                                New_Symbol
                                  ((Kind => Literal, Of_Type => S, Is_Private => O.Is_Private, others => <>), N, Into);
                              pragma Unreferenced (Ignored);
                           begin
                              null;
                           end;
                        end if;
                        N := N + 2;
                     end loop;
                  end if;
               end if;
               if Is_Record then
                  Declare_Components (Id, S, Mine);
               end if;
               U.Symbols.Data (S).Has_Members := True;
               return S;
            when Plain =>
               --  X renames Y;
               if not Given.Is_Library and then Kind (I.A) = Identifier and then V (I.A + 1) = K_Renames then
                  return New_Symbol ((Common (Object) with delta Has_Mode => True), I.A, Outside);
               end if;
               N := U.Symbols.Count;
               K := Declare_Objects (I.A, I.B - 1, Outside, Common (Object));
               return (if K = 0 then None else N);
            when Use_Clause =>
               Place_Lists.Append (U.Uses, (Outside, (I.A, I.B), others => <>));
               return None;
            when others =>
               return None;
         end case;
      end Declare_Item;

      procedure Declare_Items (First : Natural; Into : Integer; O : Options := (others => <>)) is
         I       : Natural := First;
         Ignored : Integer;
      begin
         while I /= 0 loop
            Ignored := Declare_Item (I, Into, O);
            I := T.Items.Data (I).Next;
         end loop;
      end Declare_Items;

      --  Labels, blocks, loops, accept statements and extended returns, also those inside other statements. A statement
      --  that declares something for its own inside gets a scope. Declarations of a block are left to Declare_Items.
      procedure Declare_Statements (First : Natural; Into : Integer) is
         Id      : Natural := First;
         Inner   : Integer;
         Ignored : Integer;
         Unused  : Natural;
         K       : Integer;
      begin
         while Id /= 0 loop
            declare
               I : constant Item := T.Items.Data (Id);
            begin
               if I.Label >= 0 then
                  Ignored := New_Symbol ((Kind => Label_Symbol, Item => Id, others => <>), I.Label, Into);
               end if;
               Inner := Into;
               case I.Kind is
                  when Label =>
                     if Kind (I.A + 1) = Identifier then
                        Ignored := New_Symbol ((Kind => Label_Symbol, Item => Id, others => <>), I.A + 1, Into);
                     end if;
                  when Accept_Stmt =>
                     Inner := New_Scope (None, Into, I.A, I.B);
                     K := I.A + 2;
                     if V (K) = Open_Paren and then V (Close (K) + 1) = Open_Paren then
                        K := Close (K) + 1;  --  behind the index of a family
                     end if;
                     if V (K) = Open_Paren then
                        Declare_Parameters (K, Inner, A_Parameter);
                     end if;
                  when Block_Stmt =>
                     Inner := New_Scope (None, Into, I.A, I.B);
                     Declare_Items (List_Of (Id, Declarations), Inner);
                  when For_Stmt =>
                     Inner := New_Scope (None, Into, I.A, I.B);
                     K := I.A + (if I.Label >= 0 then 3 else 1);
                     if Kind (K) = Identifier then
                        Ignored :=
                          New_Symbol
                            ((Kind         => Object,
                              Item         => Id,
                              Is_Constant  => True,
                              Is_Loop      => True,
                              Subtype_Mark => (if V (K + 1) = Colon then (K + 2, Find (K, I.B, K_Of)) else No_Range),
                              others       => <>),
                             K,
                             Inner);
                     end if;
                  when Return_Stmt =>
                     if Kind (I.A + 1) = Identifier and then V (I.A + 2) = Colon then
                        Inner := New_Scope (None, Into, I.A, I.B);
                        Unused :=
                          Declare_Objects
                            (I.A + 1,
                             T.Parts.Data (I.Parts).Line.Last - 1,
                             Inner,
                             (Kind => Object, Item => Id, others => <>));
                     end if;
                  when others =>
                     null;
               end case;
               Declare_Statement_Parts (Id, Inner);
               Id := I.Next;
            end;
         end loop;
      end Declare_Statements;

      --  What the statements of an item declare, those of its exception handlers included. `when E : others =>`
      --  declares E for its handler. In the parts of an item, the line of an arm is followed by the list of its
      --  statements, and that by the line of the next arm or of the end: the parser gives no item where the end is
      --  missing.
      procedure Declare_Statement_Parts (Id : Positive; Into : Integer) is
         P       : Natural := T.Items.Data (Id).Parts;
         Inner   : Integer := Into;
         K       : Integer;
         Ignored : Integer;
      begin
         while P /= 0 loop
            if T.Parts.Data (P).Is_List then
               if T.Parts.Data (P).Role in No_Role | Statements then
                  Declare_Statements (T.Parts.Data (P).First, Inner);
               end if;
               Inner := Into;
            elsif T.Parts.Data (P).Is_Arm then
               K := T.Parts.Data (P).Line.First;
               if Kind (K + 1) = Identifier and then V (K + 2) = Colon then
                  --  up to that line behind the statements
                  Inner :=
                    New_Scope (None, Into, K, T.Parts.Data (T.Parts.Data (T.Parts.Data (P).Next).Next).Line.First);
                  Ignored :=
                    New_Symbol
                      ((Kind => Object, Is_Constant => True, Is_Loop => True, Is_Handler => True, others => <>),
                       K + 1,
                       Inner);
               end if;
            end if;
            P := T.Parts.Data (P).Next;
         end loop;
      end Declare_Statement_Parts;

      --  The latest scope that holds From .. To - 1. Scopes nest, and those found in the tree were made from the
      --  outside in, so the latest is the innermost.
      --  A scope that Declare_Handlers has made reaches further than its handler. It is found instead of older ones
      --  inside it, also as the parent of what is declared there afterwards.
      function Scope_Around (From, To : Integer) return Integer is
         R : Integer := 0;
      begin
         for I in 0 .. U.Scopes.Count - 1 loop
            if U.Scopes.Data (I).A <= From and then U.Scopes.Data (I).B >= To then
               R := I;
            end if;
         end loop;
         return R;
      end Scope_Around;

      procedure Read_Withs (Id : Positive) is
         I    : constant Item := T.Items.Data (Id);
         K    : Integer := I.A;
         From : Integer;
      begin
         while Kind (K) = Keyword loop
            K := K + 1;
         end loop;
         From := K;
         while K < I.B loop
            if V (K) in Comma | Semicolon then
               Place_Lists.Append (U.Withs, (Id, (From, K), others => <>));
               From := K + 1;
            end if;
            K := K + 1;
         end loop;
      end Read_Withs;

      --  The context clauses belong to scope 0. Only the first unit is declared; the page reports a second one.
      procedure Declare_Units is
         Id : Natural := T.First;
         S  : Integer;
      begin
         while Id /= 0 loop
            case T.Items.Data (Id).Kind is
               when With_Clause =>
                  Read_Withs (Id);
               when Use_Clause =>
                  Place_Lists.Append (U.Uses, (0, (T.Items.Data (Id).A, T.Items.Data (Id).B), others => <>));
               when Pragma_Item | Error =>
                  null;
               when others =>
                  if U.Main = None then
                     S := Declare_Item (Id, 0, (Is_Library => True, others => <>));
                     if S /= None then
                        U.Main := S;
                        U.Root := Integer'Max (U.Symbols.Data (S).Inside, 0);
                        U.Main_Item := Id;
                     end if;
                  end if;
            end case;
            Id := T.Items.Data (Id).Next;
         end loop;
      end Declare_Units;

      --  Profiles of callback types: access procedure (Pin : Natural).
      procedure Declare_Callbacks is
         First : Natural;
      begin
         for K in 2 .. Size - 1 loop
            if V (K) in K_Procedure | K_Function
                 and then V (K + 1) = Open_Paren
                 and then (V (K - 1) = K_Access or else (V (K - 1) = K_Protected and then V (K - 2) = K_Access))
            then
               First := U.Symbols.Count;
               Declare_Parameters
                 (K + 1, New_Scope (None, Scope_Around (K, Close (K + 1)), K, Close (K + 1) + 1), A_Parameter);
               for I in First .. U.Symbols.Count - 1 loop
                  U.Symbols.Data (I).Is_Callback := True;
               end loop;
            end if;
         end loop;
      end Declare_Callbacks;

      --  `when E : others =>` that Declare_Statement_Parts has not seen, because the text around it cannot be parsed
      --  yet or belongs to a second unit. The scope begins at when and ends with the scope around it, because the end
      --  of the handler is not known; so it also holds the handlers that follow.
      procedure Declare_Handlers is
         Outer   : Integer;
         Ignored : Integer;
      begin
         for K in 1 .. Size - 1 loop
            if V (K) = K_When
                 and then Kind (K + 1) = Identifier
                 and then V (K + 2) = Colon
                 and then (for all I in 0 .. U.Symbols.Count - 1 => U.Symbols.Data (I).Tok /= K + 1)
            then
               Outer := Scope_Around (K, K + 1);
               Ignored :=
                 New_Symbol
                   ((Kind => Object, Is_Constant => True, Is_Loop => True, Is_Handler => True, others => <>),
                    K + 1,
                    New_Scope (None, Outer, K, U.Scopes.Data (Outer).B));
            end if;
         end loop;
      end Declare_Handlers;

      --  Quantified expressions and iterated associations introduce a name inside their parentheses or brackets,
      --  declare expressions any number of them. The scope of a name ends with the parenthesis or bracket around it. In
      --  a declare expression each declaration ends with a semicolon; the expression behind begin has none, which ends
      --  the loop.
      procedure Declare_In_Expressions is
         N, E, D : Integer;
         Ignored : Integer;
      begin
         for K in 1 .. Size - 1 loop
            if V (K) = K_Declare and then V (K - 1) = Open_Paren then
               D := New_Scope (None, Scope_Around (K, Close (K - 1)), K, Close (K - 1));
               N := K + 1;
               loop
                  E := Find (N, Close (K - 1), Semicolon);
                  exit when E < 0;
                  if Kind (N) = Identifier and then V (N + 1) = K_Renames then
                     Ignored := New_Symbol ((Kind => Object, Is_Loop => True, others => <>), N, D);
                  else
                     Ignored := Declare_Objects (N, E, D, (Kind => Object, Is_Loop => True, others => <>));
                  end if;
                  N := E + 1;
               end loop;
            elsif V (K) = K_For
                    and then V (K - 1) in Open_Paren | Open_Bracket | Comma
                    and then V (K - 3) /= K_Entry  --  the index of an entry body is declared with that
            then
               N := (if V (K + 1) in K_All | K_Some then K + 2 else K + 1);
               if Kind (N) = Identifier then
                  E := K;
                  D := 0;
                  while E < Size loop
                     case V (E) is
                        when Open_Paren | Open_Bracket =>
                           D := D + 1;
                        when Close_Paren | Close_Bracket =>
                           D := D - 1;
                           exit when D < 0;
                        when Semicolon =>
                           exit when D <= 0;
                        when others =>
                           null;
                     end case;
                     E := E + 1;
                  end loop;
                  Ignored :=
                    New_Symbol
                      ((Kind => Object, Is_Constant => True, Is_Loop => True, others => <>),
                       N,
                       New_Scope (None, Scope_Around (K, E), K, E));
               end if;
            end if;
         end loop;
      end Declare_In_Expressions;

      --  The innermost scope of each token: outer ones first, each paints over those
      --  around it. That is right because scopes nest: sorted by their beginning, and the longer one first where that
      --  is the same, none comes ahead of one that is around it. Of two equal ones the later one stays on top.
      --  An insertion sort, since most scopes are made in this order.
      procedure Paint_Scopes is
         J : Integer;

         function Is_Ahead (X, Y : Scope) return Boolean is (X.A < Y.A or else (X.A = Y.A and then X.B > Y.B));
      begin
         Number_Lists.Clear (Order);
         for I in 0 .. U.Scopes.Count - 1 loop
            Number_Lists.Append (Order, I);
            J := I;
            while J > 0 and then Is_Ahead (U.Scopes.Data (I), U.Scopes.Data (Order.Data (J - 1))) loop
               Order.Data (J) := Order.Data (J - 1);
               J := J - 1;
            end loop;
            Order.Data (J) := I;
         end loop;
         Number_Lists.Clear (U.Scope_At);
         for K in 0 .. Size - 1 loop
            Number_Lists.Append (U.Scope_At, 0);
         end loop;
         for I in 0 .. Order.Count - 1 loop
            for K in U.Scopes.Data (Order.Data (I)).A .. Integer'Min (U.Scopes.Data (Order.Data (I)).B, Size) - 1 loop
               U.Scope_At.Data (K) := Order.Data (I);
            end loop;
         end loop;
      end Paint_Scopes;

      Context : Integer;
   begin
      Match (T, U.Matching);
      Symbol_Lists.Clear (U.Symbols);
      Scope_Lists.Clear (U.Scopes);
      Place_Lists.Clear (U.Uses);
      Place_Lists.Clear (U.Withs);
      Place_Lists.Clear (U.Ends);
      U.Main := None;
      U.Main_Item := None;
      U.Root := None;
      Context := New_Scope (None, None, 0, Size);
      pragma Assert (Context = 0);
      Declare_Units;

      --  These three look for the scope around a place, so they come after the scopes of the tree.
      Declare_Callbacks;
      Declare_Handlers;
      Declare_In_Expressions;
      Paint_Scopes;
   end Declare_All;

   procedure Free (U : in out Declarations_Of_Unit) is
   begin
      Symbol_Lists.Free (U.Symbols);
      Scope_Lists.Free (U.Scopes);
      Place_Lists.Free (U.Uses);
      Place_Lists.Free (U.Withs);
      Place_Lists.Free (U.Ends);
      Number_Lists.Free (U.Matching);
      Number_Lists.Free (U.Scope_At);
   end Free;

end Model;
