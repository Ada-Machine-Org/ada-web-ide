--  SPDX-License-Identifier: AGPL-3.0-or-later
separate (Worlds)

--  Two types can have a literal of the same name, and a function can have it too. Which one is meant follows from the
--  type that the place expects:
--    X := Ok;  X = Ok  X in Ok | Bad  case X is when Ok =>   the type of X
--    P (Ok)  P (V => Ok)  (State => Ok)  Table (Ok)          the type of the parameter, component or index
--    return Ok;  T'(Ok)  (if C then Ok else Bad)             the type of the result, T, or that of the parenthesis
--  Where the type is not found, or does not leave exactly one, the token keeps its meaning and becomes Unsure.
--
--  Runs after Walk, because it needs the meanings of the names around a literal. There is no expression tree, so it
--  looks at the tokens ahead of a name and behind it. Operands of literals are names, calls and the like, never sums:
--  that keeps this short.
procedure Settle_Literals (W : in out World; U : Unit_Access) is
   Count     : constant Natural := Size (U);
   Max_Depth : constant := 50;  --  of parentheses around a literal; protects the stack

   --  What is known about a token; None where there is nothing
   type Place_Of_Token is record
      Around   : Integer := None;  --  the innermost open parenthesis or bracket around it
      Open     : Integer := None;  --  of a closing parenthesis: its counterpart
      Argument : Natural := 0;  --  how many commas are ahead of it in that parenthesis
      Of_Case  : Integer := None;  --  of `when`: its `case`
      Init_Of  : Integer := None;  --  the symbol whose initial value begins here
      Has_With : Boolean := False;  --  of an open parenthesis: (Parent with ...)
      Is_Vague : Boolean := False;  --  Unsure
      Is_Done  : Boolean := False;  --  a shared name whose meaning is final
   end record;
   package Place_Lists is new Growing (Place_Of_Token);
   Places : Place_Lists.List;

   --  A type: a symbol, or the token `array` of a type without a name. Neither: it is not known.
   type Wanted is record
      T       : Ref;
      U       : Unit_Access;
      At_Tok  : Integer := None;
      Is_Mark : Boolean := False;  --  the name was that of the type, not of something of this type
   end record;
   Unknown : constant Wanted := (others => <>);

   function Is_Known (X : Wanted) return Boolean is (Is_Kind (X.T, Type_Symbol) or else X.At_Tok /= None);

   procedure Fill_Places is
      type Level is record
         Tok      : Integer;  --  an open parenthesis, a bracket or `case`
         Argument : Natural := 0;
      end record;
      package Level_Lists is new Growing (Level);
      Levels : Level_Lists.List;
      Paren  : Integer := None;  --  the innermost one in Levels, as an index

      procedure Find_Paren is
      begin
         Paren := Levels.Count - 1;
         while Paren >= 0 and then V (U, Levels.Data (Paren).Tok) not in Open_Paren | Open_Bracket loop
            Paren := Paren - 1;
         end loop;
         Paren := (if Paren < 0 then None else Paren);
      end Find_Paren;

      P : Place_Of_Token;
   begin
      for K in 0 .. Count - 1 loop
         P := (others => <>);
         if V (U, K) in Close_Paren | Close_Bracket and then Paren /= None then
            if V (U, K) = Close_Paren and then V (U, Levels.Data (Paren).Tok) = Open_Paren then
               P.Open := Levels.Data (Paren).Tok;
            end if;
            Levels.Count := Paren;  --  with each `case` of an expression inside
            Find_Paren;
         elsif V (U, K) = K_Case and then V (U, K - 1) = K_End then
            if Levels.Count > 0 and then V (U, Levels.Data (Levels.Count - 1).Tok) = K_Case then
               Levels.Count := Levels.Count - 1;
            end if;
         elsif V (U, K) = K_When
                 and then Levels.Count > 0
                 and then V (U, Levels.Data (Levels.Count - 1).Tok) = K_Case
         then
            P.Of_Case := Levels.Data (Levels.Count - 1).Tok;
         end if;
         if Paren /= None then
            P.Around := Levels.Data (Paren).Tok;
            P.Argument := Levels.Data (Paren).Argument;
            if V (U, K) = Comma then
               Levels.Data (Paren).Argument := P.Argument + 1;
            elsif V (U, K) = K_With then
               Places.Data (P.Around).Has_With := True;
            end if;
         end if;
         Place_Lists.Append (Places, P);
         if V (U, K) in Open_Paren | Open_Bracket then
            Level_Lists.Append (Levels, (Tok => K, others => <>));
            Paren := Levels.Count - 1;
         elsif V (U, K) = K_Case and then V (U, K - 1) /= K_End then
            Level_Lists.Append (Levels, (Tok => K, others => <>));
         end if;
      end loop;
      Level_Lists.Free (Levels);
      for S in 0 .. U.D.Symbols.Count - 1 loop
         if U.D.Symbols.Data (S).Init.First in 0 .. Count - 1 then
            Places.Data (U.D.Symbols.Data (S).Init.First).Init_Of := S;
         end if;
      end loop;
      for I in 0 .. Unsure.Count - 1 loop
         if Unsure.Data (I).U = U then
            Places.Data (Unsure.Data (I).K).Is_Vague := True;
         end if;
      end loop;
   end Fill_Places;

   function Around (K : Integer) return Integer is (if K in 0 .. Count - 1 then Places.Data (K).Around else None);

   --  Types --

   --  The type in tokens R of Of_U, which can be `array (...) of ...`
   function At_Mark (Of_U : Unit_Access; R : Token_Range) return Wanted is
   begin
      for K in R.First .. R.Last - 1 loop
         if V (Of_U, K) = K_Array then
            return (Nothing, Of_U, K, False);
         end if;
         exit when Kind (Of_U, K) /= Keyword;
      end loop;
      return (T => Type_At (W, R, Of_U), others => <>);
   end At_Mark;

   function Primary
     (Of_U : Unit_Access; K : Integer; Last : out Integer; Depth : Natural; Stop : Integer := Integer'Last)
      return Wanted;

   Loops : Natural := 0;  --  calls of Type_Of_Loop; in a text with errors a parameter can stand in its own range

   function Element_Type (X : Wanted) return Wanted;

   --  Of `for I in ...`, whose parameter is R: a type or two bounds; of `for E of ...`: the component of an array
   function Type_Of_Loop (R : Ref) return Wanted is
      K    : constant Integer := Sym (R).Tok + (if V (R.U, Sym (R).Tok + 2) = K_Reverse then 3 else 2);
      Last : Integer;
      X    : Wanted;
   begin
      if V (R.U, Sym (R).Tok + 1) not in K_In | K_Of or else Loops > 1 then
         return Unknown;
      end if;
      Loops := Loops + 1;
      X := Primary (R.U, K, Last, 0);
      if V (R.U, Sym (R).Tok + 1) = K_Of then
         X := Element_Type (X);
      elsif not Is_Known (X) and then V (R.U, Last + 1) = Dots then
         X := Primary (R.U, Last + 2, Last, 0);
      end if;
      Loops := Loops - 1;
      X.Is_Mark := False;
      return X;
   end Type_Of_Loop;

   function Type_Of_Symbol (R : Ref) return Wanted is
     (if not Is_Symbol (R)
      then Unknown
      elsif Sym (R).Is_Loop and then not Is_Set (Sym (R).Subtype_Mark)
      then Type_Of_Loop (R)
      elsif Is_Set (Sym (R).Subtype_Mark)
      then At_Mark (R.U, Sym (R).Subtype_Mark)
      else (T => Type_Of (W, R), others => <>));

   --  The type with structure, behind an access type too
   function Structure_Of (X : Wanted) return Wanted is
      B : Ref;
   begin
      if X.At_Tok /= None or else not Is_Known (X) then
         return X;
      end if;
      B := Base_Type (W, X.T);
      if Is_Symbol (B) and then Is_Set (Sym (B).Definition) then
         if V (B.U, Sym (B).Definition.First) = K_Array then
            return (Nothing, B.U, Sym (B).Definition.First, False);
         elsif V (B.U, Sym (B).Definition.First) = K_Access then
            B := Base_Type (W, Type_At (W, Sym (B).Definition, B.U));
            if Is_Symbol (B)
                 and then Is_Set (Sym (B).Definition)
                 and then V (B.U, Sym (B).Definition.First) = K_Array
            then
               return (Nothing, B.U, Sym (B).Definition.First, False);
            end if;
         end if;
      end if;
      return (T => B, others => <>);
   end Structure_Of;

   --  A component of record type X, also through an access type
   function Component_In (X : Wanted; N : Name) return Ref is
      S : constant Wanted := Structure_Of (X);
   begin
      return (if S.At_Tok /= None or else not Is_Known (S) then Nothing else Component_Of (W, S.T, N));
   end Component_In;

   --  The type of index I of array type X, from 0 on
   function Index_Type (X : Wanted; I : Natural; Depth : Natural) return Wanted is
      S    : constant Wanted := Structure_Of (X);
      K    : Integer := S.At_Tok + 2;
      Left : Natural := I;
      Last : Integer;
   begin
      if S.At_Tok = None or else V (S.U, S.At_Tok + 1) /= Open_Paren then
         return Unknown;
      end if;
      while Left > 0 loop
         exit when K >= Close (S.U, S.At_Tok + 1);
         Left := Left - (if V (S.U, K) = Comma then 1 else 0);
         K := (if V (S.U, K) = Open_Paren then Close (S.U, K) else K) + 1;
      end loop;
      return R : Wanted := (if Left > 0 then Unknown else Primary (S.U, K, Last, Depth + 1)) do
         R.Is_Mark := False;
      end return;
   end Index_Type;

   --  The type of the components of array type X
   function Element_Type (X : Wanted) return Wanted is
      S : constant Wanted := Structure_Of (X);
      K : Integer;
   begin
      if S.At_Tok = None or else V (S.U, S.At_Tok + 1) /= Open_Paren then
         return Unknown;
      end if;
      K := Close (S.U, S.At_Tok + 1) + 1;
      return (if V (S.U, K) = K_Of then At_Mark (S.U, (K + 1, Size (S.U))) else Unknown);
   end Element_Type;

   function Has_One_Index (X : Wanted) return Boolean is
      S : constant Wanted := Structure_Of (X);
   begin
      return S.At_Tok /= None and then not Is_Known (Index_Type (S, 1, 0));
   end Has_One_Index;

   --  What is asked about a subprogram: its result, or a parameter by number or by name
   type Questions is record
      Is_Result : Boolean := False;
      Number    : Natural := 0;
      Named     : Name := Nameless;
   end record;

   --  The answer for the call whose name ends at token K, which was taken for R. Overloads in other scopes than that of
   --  R are not hidden. Of those that can take these arguments all have to give the same answer, else it is not known.
   function Ask (R : Ref; K : Integer; Question : Questions) return Wanted is
      First          : constant Natural := Choices.Count;
      First_Argument : constant Natural := Arguments.Count;

      function Answer (Choice : Ref) return Wanted is
         C : constant Ref := (if Sym (Choice).Is_Instance then Follow (W, Choice) else Choice);
      begin
         return
           (if not Is_Kind (C, Subprogram_Symbol)
            then Unknown
            elsif Question.Is_Result
            then Type_Of_Symbol (C)
            elsif Question.Named /= Nameless
            then Type_Of_Symbol (Parameter_Named (C, Question.Named))
            else Type_Of_Symbol (Parameter_Of (C, Question.Number)));
      end Answer;

      X, Y   : Wanted := Unknown;
      Is_Set : Boolean := False;
   begin
      if V (U, K + 1) = Open_Paren then
         Append_Arguments (U, K + 1);
      end if;
      if V (U, K - 1) /= Dot then
         Append_Others (W, U, K, R);
      end if;
      if Choices.Count = First then
         X := Answer (R);
      else
         Ref_Lists.Append (Choices, R);
         for I in First .. Choices.Count - 1 loop
            if Fits (W, Choices.Data (I), First_Argument) then
               Y := Answer (Choices.Data (I));
               if Is_Set and then Y /= X then
                  X := Unknown;
                  exit;
               end if;
               X := Y;
               Is_Set := True;
            end if;
         end loop;
      end if;
      Choices.Count := First;
      Arguments.Count := First_Argument;
      return X;
   end Ask;

   --  F'Result stands behind the profile of F, so it is the nearest function of that name ahead of token K.
   function Result_Of_Declared (Of_U : Unit_Access; K : Integer) return Wanted is
      D : Integer;
   begin
      for I in reverse 0 .. K - 1 loop
         D := Of_U.Flag.Data (I).Declared;
         if D /= None
              and then Is_Kind ((Of_U, D), Subprogram_Symbol)
              and then Value (Of_U, I) = Value (Of_U, K)
         then
            return Type_Of_Symbol ((Of_U, D));
         end if;
      end loop;
      return Unknown;
   end Result_Of_Declared;

   --  What a name denotes; for this unit it is known by now.
   function Meaning_At (Of_U : Unit_Access; K : Integer; Otherwise : Ref) return Ref is
     (if Of_U /= U
      then Otherwise
      elsif Places.Data (K).Is_Vague
      then Nothing
      elsif Is_Symbol (Refs.Data (K))
      then Refs.Data (K)
      else Otherwise);

   --  The type of the name, call, conversion or attribute that begins at token K; Last is its last token. Reads no
   --  further than Stop.
   function Primary
     (Of_U : Unit_Access; K : Integer; Last : out Integer; Depth : Natural; Stop : Integer := Integer'Last)
      return Wanted
   is
      N        : Name_End;
      R        : Ref;
      X        : Wanted;
      Is_Call  : Boolean;  --  a parenthesis that follows holds arguments, no index
      Is_Slice : Boolean;
   begin
      Last := K;
      if Kind (Of_U, K) /= Identifier or else Depth > Max_Depth then
         return Unknown;
      end if;
      N := Name_At (W, Of_U, K, Scope_At (Of_U, K), Of_U, Is_Plain => True);
      Last := N.Tok;
      R := Meaning_At (Of_U, Last, N.Last);
      if Of_U = U and then not Is_Symbol (R) and then not Places.Data (Last).Is_Vague then
         while Last > K and then not Is_Symbol (Refs.Data (Last)) loop
            Last := Last - 2;  --  Pointer.Component: the loop below knows more
         end loop;
         R := Meaning_At (U, Last, Nothing);
      end if;
      Is_Call := Is_Kind (R, Subprogram_Symbol) and then (Sym (R).Parameters > 0 or else Sym (R).Is_Instance);
      if Is_Kind (R, Type_Symbol) then
         X := (T => R, Is_Mark => True, others => <>);
      elsif Is_Symbol (R)
              and then Sym (R).Kind in Literal | Subprogram_Symbol
              and then Is_In (W.Shared, Value (Of_U, Last))
              and then not (Of_U = U and then Places.Data (Last).Is_Done)
      then
         X := Unknown;  --  may be another one
      elsif Of_U = U and then Is_Kind (R, Subprogram_Symbol) then
         X :=
           (if not Is_Call
                 and then V (U, Last + 1) = Open_Paren
                 and then V (U, Last - 1) /= Dot
                 and then Has_Other (W, U, Last, R)
            then Unknown
            else Ask (R, Last, (Is_Result => True, others => <>)));
      else
         X := Type_Of_Symbol (R);
      end if;
      while Last < Stop loop
         if V (Of_U, Last + 1) = Open_Paren then
            if not Is_Call and then not X.Is_Mark then
               Is_Slice := False;
               for I in Last + 2 .. Close (Of_U, Last + 1) - 1 loop
                  Is_Slice := Is_Slice or else V (Of_U, I) = Dots;
               end loop;
               X := (if Is_Slice then X else Element_Type (X));
            end if;
            Is_Call := False;
            Last := Close (Of_U, Last + 1);
         elsif V (Of_U, Last + 1) = Tick and then V (Of_U, Last + 2) = Open_Paren then
            Last := Close (Of_U, Last + 2);
         elsif V (Of_U, Last + 1) = Tick and then Last + 2 < Size (Of_U) then
            declare
               A : constant String := Unicode_Text.Lower (Image (Of_U, Last + 2));
            begin
               if A = "result" then
                  X := Result_Of_Declared (Of_U, Last);
               elsif A in "first" | "last" | "range" and then Structure_Of (X).At_Tok /= None then
                  X := Index_Type (X, 0, Depth + 1);
               elsif not (A in "old" | "loop_entry"
                            or else (X.Is_Mark
                                       and then A in "first" | "last" | "range" | "succ" | "pred" | "val" | "min"
                                                  | "max" | "value" | "base" | "enum_val"))
               then
                  X := Unknown;
               end if;
            end;
            Last := Last + 2;
         elsif V (Of_U, Last + 1) = Dot and then V (Of_U, Last + 2) = K_All then
            if Is_Symbol (X.T) then
               R := Base_Type (W, X.T);
               if Is_Symbol (R)
                    and then Is_Set (Sym (R).Definition)
                    and then V (R.U, Sym (R).Definition.First) = K_Access
               then
                  X := At_Mark (R.U, (Sym (R).Definition.First + 1, Sym (R).Definition.Last));
               end if;
            end if;
            Last := Last + 2;
         elsif V (Of_U, Last + 1) = Dot and then Kind (Of_U, Last + 2) = Identifier then
            X := Type_Of_Symbol (Component_In (X, Value (Of_U, Last + 2)));  --  Table (I).State
            Last := Last + 2;
         else
            exit;
         end if;
      end loop;
      return X;
   end Primary;

   --  Where the name or call begins that ends at token K; None if none does
   function Start_Of (K : Integer) return Integer is
      S : Integer := K;
   begin
      while S in 0 .. Count - 1 loop
         if V (U, S) = Close_Paren then
            S := Places.Data (S).Open;
            if S = None then
               return None;
            elsif V (U, S - 1) = Tick then
               S := S - 2;
            elsif Kind (U, S - 1) = Identifier or else V (U, S - 1) = Close_Paren then
               S := S - 1;
            else
               return S;
            end if;
         elsif V (U, S - 1) in Dot | Tick then
            S := S - 2;
         else
            return (if Kind (U, S) = Identifier then S else None);
         end if;
      end loop;
      return None;
   end Start_Of;

   --  The type of what ends at token K
   function Primary_Before (K : Integer; Depth : Natural) return Wanted is
      S    : constant Integer := Start_Of (K);
      Last : Integer;
      X    : Wanted;
   begin
      if S = None or else V (U, S - 1) in Plus | Minus | Star | Slash | Ampersand | Power | K_Mod | K_Rem | K_Abs then
         return Unknown;
      end if;
      X := Primary (U, S, Last, Depth + 1, Stop => K);
      return (if Last = K then X else Unknown);
   end Primary_Before;

   --  Of the function around token K
   function Result_At (K : Integer) return Wanted is
      S : Integer := Scope_At (U, K);
   begin
      while S /= None and then not Is_Kind (Owner_Of ((U, S)), Subprogram_Symbol) loop
         S := U.D.Scopes.Data (S).Parent;
      end loop;
      return (if S = None then Unknown else Type_Of_Symbol (Owner_Of ((U, S))));
   end Result_At;

   --  Places --

   --  An operand next to one of these says nothing about the whole
   function Is_Operator (Word : Words) return Boolean is
     (Word in Plus | Minus | Star | Slash | Ampersand | Power | K_Mod | K_Rem);

   function Expected (From, To : Integer; Depth : Natural) return Wanted;

   function Has_Callee (Open : Integer) return Boolean is
     (Kind (U, Open - 1) = Identifier or else V (U, Open - 1) = Close_Paren);

   --  Element I, from 0 on, of the aggregate of type X at Open, without names
   function Element_At (X : Wanted; I : Natural; Open : Integer) return Wanted is
      S     : constant Wanted := Structure_Of (X);
      M     : Ref;
      Scope : Integer;
   begin
      if S.At_Tok /= None then
         return (if Has_One_Index (S) then Element_Type (S) else Unknown);
      elsif not Is_Known (S) or else Places.Data (Open).Has_With or else Derived_At (S.T) /= None or else Members_Of (S.T) = None then
         return Unknown;
      end if;
      Scope := Members_Of (S.T);
      if (for some K in S.T.U.D.Scopes.Data (Scope).A .. S.T.U.D.Scopes.Data (Scope).B - 1 => V (S.T.U, K) = K_Case)
      then
         return Unknown;  --  which components there are depends on a discriminant
      end if;
      M := (S.T.U, First_In (S.T.U, Scope));
      for J in 1 .. I loop
         exit when M.S = None;
         Next (M);
      end loop;
      return (if M.S /= None and then Is_Kind (M, Component) then Type_Of_Symbol (M) else Unknown);
   end Element_At;

   --  Argument or index I, from 0 on, in the parenthesis at Open, which has something ahead of it
   function Argument_At (Open : Integer; I : Natural; Depth : Natural) return Wanted is
      Start : constant Integer := Start_Of (Open - 1);
      R     : Ref;
      X     : Wanted;
      M     : Ref;
   begin
      if Start = None or else Places.Data (Start).Is_Vague or else Places.Data (Open - 1).Is_Vague then
         return Unknown;
      elsif V (U, Open - 2) = Tick then
         X := Primary_Before (Open - 3, Depth);
         return
           (if X.Is_Mark
                 and then Unicode_Text.Lower (Image (U, Open - 1))
                            in "pos" | "succ" | "pred" | "image" | "wide_image" | "wide_wide_image" | "min" | "max"
                             | "enum_rep"
            then X
            else Unknown);
      end if;
      R := (if Kind (U, Open - 1) = Identifier then Refs.Data (Open - 1) else Nothing);
      if Is_Symbol (R) then
         if Is_Family (R) or else V (U, Start - 1) = K_New or else Sym (R).Kind = Package_Symbol then
            return Unknown;
         elsif Sym (R).Kind = Subprogram_Symbol then
            if Sym (R).Is_Instance then
               R := Follow (W, R);
            end if;
            if not Is_Kind (R, Subprogram_Symbol) then
               return Unknown;
            elsif Sym (R).Parameters > 0 then
               return Ask (Refs.Data (Open - 1), Open - 1, (Number => I, others => <>));
            elsif V (U, Open - 2) /= Dot and then Has_Other (W, U, Open - 1, Refs.Data (Open - 1)) then
               return Unknown;  --  an index of the result, or an argument of another one
            end if;
         elsif Sym (R).Kind = Type_Symbol then
            if Structure_Of ((T => R, others => <>)).At_Tok = None then
               --  a discriminant, or a conversion, which says nothing about its operand
               M := (R.U, First_In (R.U, Members_Of (R)));
               for J in 1 .. I loop
                  exit when M.S = None;
                  Next (M);
               end loop;
               return
                 (if M.S /= None and then Is_Kind (M, Component) and then Sym (M).Item = None
                  then Type_Of_Symbol (M)
                  else Unknown);
            end if;
            return Index_Type ((T => R, others => <>), I, Depth);
         end if;
         return Index_Type (Type_Of_Symbol (R), I, Depth);
      end if;
      X := Primary_Before (Open - 1, Depth);
      return (if X.Is_Mark then Unknown else Index_Type (X, I, Depth));
   end Argument_At;

   --  The only expression in the parenthesis at Open
   function Inside (Open : Integer; Depth : Natural) return Wanted is
     (if V (U, Open - 1) = Tick
      then Primary_Before (Open - 2, Depth)
      elsif Has_Callee (Open)
      then Argument_At (Open, 0, Depth)
      else Expected (Open, Close (U, Open), Depth + 1));

   --  An aggregate at Open: its type
   function Aggregate_At (Open : Integer; Depth : Natural) return Wanted is
     (if Has_Callee (Open) then Unknown else Expected (Open, Close (U, Open), Depth + 1));

   --  What stands behind the arrow at token K
   function Behind_Arrow (K : Integer; Depth : Natural) return Wanted is
      Open : constant Integer := Around (K);
      R    : constant Ref := (if K > 0 then Refs.Data (K - 1) else Nothing);
      X    : Wanted;
   begin
      if Open = None then
         return Unknown;
      elsif V (U, Open + 1) = K_Case then
         return Inside (Open, Depth);
      elsif Has_Callee (Open) then
         return
           (if Places.Data (Open - 1).Is_Vague
                 or else Start_Of (Open - 1) = None
                 or else Places.Data (Start_Of (Open - 1)).Is_Vague
                 or else not Is_Symbol (R)
                 or else not (Sym (R).Kind in Parameter | Component or else Sym (R).Is_Formal)
            then Unknown
            elsif Sym (R).Kind = Parameter and then Is_Kind (Refs.Data (Open - 1), Subprogram_Symbol)
            then Ask (Refs.Data (Open - 1), Open - 1, (Named => Value (U, K - 1), others => <>))
            else Type_Of_Symbol (R));
      end if;
      X := Structure_Of (Aggregate_At (Open, Depth));
      return
        (if X.At_Tok /= None
         then (if Has_One_Index (X) then Element_Type (X) else Unknown)
         elsif Is_Kind (R, Component)
         then Type_Of_Symbol (R)
         else Type_Of_Symbol (Component_In (X, Value (U, K - 1))));
   end Behind_Arrow;

   --  The type that the place of the expression From .. To asks for
   function Expected (From, To : Integer; Depth : Natural) return Wanted is
      A         : Integer := From;
      Open      : constant Integer := Around (From);
      Is_Choice : Boolean := V (U, To + 1) in Arrow | Bar;
      Last      : Integer;
      X         : Wanted;
      Around_It : Wanted;  --  the type for a whole range
   begin
      if Depth > Max_Depth or else Is_Operator (V (U, To + 1)) or else V (U, To + 1) in K_In | K_Not then
         return Unknown;
      end if;
      if V (U, From - 1) = K_Range then
         return Primary_Before (From - 2, Depth);
      elsif V (U, From - 1) in Equal | Not_Equal | Less | Greater | At_Least | At_Most then
         return Primary_Before (From - 2, Depth);
      elsif V (U, To + 1) in Equal | Not_Equal | Less | Greater | At_Least | At_Most then
         X := Primary (U, To + 2, Last, Depth + 1);
         return (if Is_Operator (V (U, Last + 1)) then Unknown else X);
      elsif V (U, From - 1) = Dots then
         A := Start_Of (From - 2);  --  what is around the range says more than its other bound
         X := (if A = None then Unknown else Expected (A, To, Depth + 1));
         return (if Is_Known (X) then X else Primary_Before (From - 2, Depth));
      elsif V (U, To + 1) = Dots then
         X := Primary (U, To + 2, Last, Depth + 1);
         Around_It := (if V (U, Last + 1) = Dots then Unknown else Expected (From, Last, Depth + 1));
         return (if Is_Known (Around_It) then Around_It else X);
      end if;
      if (V (U, To + 1) in K_And | K_Or | K_Xor and then V (U, From - 1) not in K_In | Bar | K_Range)
           or else (Open /= None
                      and then V (U, Open) = Open_Bracket
                      and then V (U, From - 1) in K_Then | K_Else | Arrow | Comma | Bar)
      then
         return Unknown;
      end if;
      while V (U, A - 1) = Bar loop  --  back to the first choice
         Is_Choice := True;
         A := Start_Of (A - 2);
         if V (U, A - 1) = Dots then
            A := Start_Of (A - 2);
         end if;
         if A = None then
            return Unknown;
         end if;
      end loop;
      case V (U, A - 1) is
         when K_In =>
            A := (if V (U, A - 2) = K_Not then A - 3 else A - 2);
            return (if V (U, A - 1) in K_For | K_All | K_Some then Unknown else Primary_Before (A, Depth));
         when K_Use =>
            return Primary_Before (A - 2, Depth);
         when Tick =>
            return Primary_Before (A - 2, Depth);
         when K_When =>
            A := (if Is_Choice then Places.Data (A - 1).Of_Case else None);  --  not `exit when`
            if A = None then
               return Unknown;
            end if;
            X := Primary (U, A + 1, Last, Depth + 1);
            return (if V (U, Last + 1) = K_Is then X else Unknown);
         when Assign =>
            return
              (if Places.Data (A).Init_Of /= None
               then Type_Of_Symbol ((U, Places.Data (A).Init_Of))
               else Primary_Before (A - 2, Depth));
         when K_Return =>
            return Result_At (A);
         when K_Is =>
            return (if V (U, A) = Open_Paren then Result_At (A) else Unknown);
         when K_Then | K_Else =>
            return
              (if V (U, A - 2) in K_And | K_Or or else Open = None or else V (U, Open + 1) /= K_If
               then Unknown
               else Inside (Open, Depth));
         when Arrow =>
            return Behind_Arrow (A - 1, Depth);
         when Open_Paren | Comma =>
            if Open = None then
               return Unknown;
            elsif Is_Choice then
               X := Aggregate_At (Open, Depth);
               return
                 (if V (U, Open - 1) = K_Use
                  then X  --  for T use (Ok => 1, ...)
                  elsif Has_One_Index (X)
                  then Index_Type (X, 0, Depth)
                  else Unknown);
            elsif V (U, A - 1) = Open_Paren and then V (U, To + 1) = Close_Paren then
               return Inside (Open, Depth);
            elsif Has_Callee (Open) then
               return Argument_At (Open, Places.Data (A).Argument, Depth);
            end if;
            return Element_At (Aggregate_At (Open, Depth), Places.Data (A).Argument, Open);
         when others =>
            return Unknown;
      end case;
   end Expected;

   --  All rivals of one name in one scope, or behind one prefix: a segment of Rivals. They are looked for once, since a
   --  file with register definitions can have hundreds of types with the same literals.
   type Rival_Set is record
      First, Last  : Natural := 0;
      Has_Literal  : Boolean := False;
      Has_Function : Boolean := False;
   end record;
   package Set_Lists is new Growing (Rival_Set);
   Sets       : Set_Lists.List;
   By_Scope   : Maps.Map;  --  scope and name to an index in Sets
   By_Prefix  : Maps.Map;  --  the same for a selected name
   By_Type    : Maps.Map;  --  type and index in Sets to the literal in Rivals

   --  Numbers of types, scopes, names and sets have 24 bits, slots 16, as in Look_Up.
   function Type_Key (T : Ref; Set : Natural) return Maps.Key is
     (Maps.Key (T.U.Slot) * 2**48 + Maps.Key (T.S) * 2**24 + Maps.Key (Set));

   function Set_At (K : Integer) return Natural is
      Is_Selected : constant Boolean := V (U, K - 1) = Dot and then K >= 2;
      From        : constant Ref := (if Is_Selected then Refs.Data (K - 2) else Nothing);
      Key         : constant Maps.Key :=
        (if Is_Symbol (From)
         then Maps.Key (From.U.Slot) * 2**48 + Maps.Key (From.S) * 2**24
         else Maps.Key (Scope_At (U, K)) * 2**24)
          + Maps.Key (Value (U, K));
      Known       : constant Integer := Maps.Get ((if Is_Symbol (From) then By_Prefix else By_Scope), Key);
      Set         : Rival_Set := (First => Rivals.Count, others => <>);
      R           : Ref;
   begin
      if Known /= Maps.Absent and then not (Is_Selected and then not Is_Symbol (From)) then
         return Known;
      end if;
      Append_Rivals (W, U, K, From);
      Set.Last := Rivals.Count;
      for I in Set.First .. Set.Last - 1 loop
         R := Rivals.Data (I);
         if Sym (R).Kind = Literal then
            Set.Has_Literal := True;
            Maps.Set (By_Type, Type_Key ((R.U, Sym (R).Of_Type), Sets.Count), I);
         else
            Set.Has_Function := True;
         end if;
      end loop;
      Set_Lists.Append (Sets, Set);
      if Is_Symbol (From) then
         Maps.Set (By_Prefix, Key, Sets.Count - 1);
      elsif not Is_Selected then
         Maps.Set (By_Scope, Key, Sets.Count - 1);
      end if;
      return Sets.Count - 1;
   end Set_At;

   --  The one in Set of type T, or Nothing if there is none or more than one
   function Only_One (Set : Natural; T : Ref) return Ref is
      S     : constant Rival_Set := Sets.Data (Set);
      First : constant Natural := Lineage.Count;
      I     : Integer := Maps.Absent;
      R     : Ref := Nothing;
   begin
      Append_Lineage (W, T);
      for L in First .. Lineage.Count - 1 loop
         I := Maps.Get (By_Type, Type_Key (Lineage.Data (L), Set));
         exit when I /= Maps.Absent;
      end loop;
      Lineage.Count := First;
      if I /= Maps.Absent then
         R := Rivals.Data (I);
      end if;
      if S.Has_Function then
         for J in S.First .. S.Last - 1 loop
            if Sym (Rivals.Data (J)).Kind = Subprogram_Symbol
                 and then Base_Type (W, Type_Of (W, Rivals.Data (J))) = Base_Type (W, T)
            then
               if R /= Nothing then
                  return Nothing;
               end if;
               R := Rivals.Data (J);
            end if;
         end loop;
      end if;
      return R;
   end Only_One;

   --  Token K, which means a literal or a function that can be called without arguments
   procedure Settle (K : Integer) is
      Set      : constant Natural := Set_At (K);
      S        : constant Rival_Set := Sets.Data (Set);
      Is_Alone : constant Boolean := S.Last - S.First <= 1;
      Start    : constant Integer := Start_Of (K);
      X        : Wanted;
      R        : Ref := Nothing;
   begin
      Places.Data (K).Is_Done := True;
      if not S.Has_Literal then
         return;
      end if;
      X := (if Start = None or else V (U, K + 1) in Tick | Dot | Open_Paren then Unknown else Expected (Start, K, 0));
      if Is_Kind (X.T, Type_Symbol) then
         R := Only_One (Set, X.T);
      elsif Is_Alone then
         return;
      end if;
      if R /= Nothing then
         Refs.Data (K) := R;
      elsif not Is_Alone or else not Sym (X.T).Is_Formal then
         Token_Lists.Append (Unsure, (U, K));
         Places.Data (K).Is_Vague := True;
      end if;
   end Settle;

   --  `(Name => ...)` at token K, which means a literal so far: in an aggregate of a record it is a component.
   procedure Settle_Choice (K : Integer) is
      Open : constant Integer := Around (K);
      C    : Ref;
   begin
      if Open /= None and then V (U, Open) = Open_Paren and then not Has_Callee (Open) then
         C := Component_In (Aggregate_At (Open, 0), Value (U, K));
         if C /= Nothing then
            Refs.Data (K) := C;
         end if;
      end if;
   end Settle_Choice;

   First : constant Natural := Rivals.Count;
begin
   for K in 0 .. Count - 1 loop
      if Kind (U, K) = Identifier
           and then Is_Symbol (Refs.Data (K))
           and then Sym (Refs.Data (K)).Kind in Literal | Subprogram_Symbol
           and then U.Flag.Data (K).Declared = None
      then
         if Is_Kind (Refs.Data (K), Literal) and then V (U, K + 1) = Arrow and then V (U, K - 1) in Open_Paren | Comma
         then
            if Places.Count = 0 then
               Fill_Places;
            end if;
            Settle_Choice (K);
         end if;
         if Is_In (W.Shared, Value (U, K))
              and then (Is_Kind (Refs.Data (K), Literal)
                          or else (Is_Kind (Refs.Data (K), Subprogram_Symbol)
                                     and then Sym (Refs.Data (K)).Is_Function
                                     and then V (U, K + 1) not in Open_Paren | Dot
                                     and then V (U, K - 1) /= K_End))
         then
            if Places.Count = 0 then
               Fill_Places;
            end if;
            Settle (K);
         end if;
      end if;
   end loop;
   Rivals.Count := First;
   Place_Lists.Free (Places);
   Set_Lists.Free (Sets);
   Maps.Clear (By_Scope);
   Maps.Clear (By_Prefix);
   Maps.Clear (By_Type);
end Settle_Literals;
