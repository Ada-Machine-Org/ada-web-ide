--  SPDX-License-Identifier: AGPL-3.0-or-later
with Documents;
use Documents;
with Tokens;
use Tokens;
with Unicode_Text;

package body Layout is

   Step        : constant := 3;  --  GNAT style
   Hang        : constant := 8;  --  attached comments below their line
   Comment_Max : constant := 88;  --  prose gets hard to read beyond this
   Narrowest   : constant := 24;  --  the editor does not ask for less either

   --  Indexes of tokens; also lengths, where None does not count
   type Places is array (Positive range <>) of Integer;
   None : constant := -1;

   -----------------------------------
   --  From tokens to a document --
   -----------------------------------

   --  The whole text as a document. The functions below take ranges of tokens A .. B - 1 and return the node for them.
   --  They split a range at the words or operators that bind least, and call themselves for the pieces, so what binds
   --  least is also where lines break first. Every token of a range is printed exactly once.
   --  There are no syntax errors, so parentheses match, and neither they nor items are nested deeper than
   --  Tokens.Max_Depth. But the parser does not look into expressions: whatever stands in one must be laid out somehow,
   --  and the last resort is Primary, tokens in a row.
   --  Width decides only whether things are lined up; see Paddings.
   function Document_Of (T : in out Syntax.Tree; Width : Positive) return Node is
      use Syntax;
      S : Source renames T.Source;

      Skip_Lead, Skip_Trail : Integer := None;  --  tokens whose comments are laid out by the line they belong to

      --  Word, kind and length of token K; Close is the closing parenthesis of an opening one
      function V (K : Integer) return Words is (Word_At (S, K)) with Inline;
      function Is_Kw (K : Integer; W : Keywords) return Boolean is (Is_Keyword (S, K, W)) with Inline;
      function Is_Kw (K : Integer) return Boolean is (Kind_At (S, K) = Keyword) with Inline;
      function Close (K : Integer) return Integer is (S.List.Data (K).Match) with Inline;
      function Length (K : Integer) return Natural is (S.List.Data (K).Length) with Inline;

      function Notes_Of (L : Slice; Own : Boolean := True) return Node is
        (if Is_Empty (L) then Nothing else Comments (L.First, L.Last, Own));

      --  Token K with its comments, except those that Skip_Lead and Skip_Trail leave to Line and Block
      function Atom (K : Integer) return Node is
         X : Tokens.Token renames S.List.Data (K);
         R : Node := Documents.Token (K, X.Length);
      begin
         if not Is_Empty (X.Lead) and then K /= Skip_Lead then
            R := Notes_Of (X.Lead) & R;
         end if;
         if not Is_Empty (X.Trail) and then K /= Skip_Trail then
            R := R & Notes_Of (X.Trail, Own => False);
         end if;
         return R;
      end Atom;

      --  Is the sign at K one of a number, not an operator between two?
      function Is_Unary (K, A : Integer) return Boolean is
        (K = A
           or else V (K - 1)
             in Minus | Plus | Star | Slash | Ampersand | Equal | Less | Greater | Bar | Comma | Semicolon | Open_Paren | Assign | Arrow | Power | Not_Equal | At_Most | At_Least | Dots
           or else (Is_Kw (K - 1) and then V (K - 1) /= K_All));

      type Searches is
        (Marks,  --  one of a set of words, whatever its kind
         Keyword_Marks,  --  one of a set of keywords
         Logical, Relations, Sums, Products,  --  operators, by precedence
         If_Parts, Aspect_Parts, Constraints);

      --  Is token K of A .. B - 1 one that the search is for? If a word stands in several constructs, the token next to
      --  it tells them apart: `and then`, `or else`, `not in`, `with private`, `with record`.
      function Holds (K, A, B : Integer; Search : Searches; Set : Word_Set) return Boolean is
        (case Search is
           when Marks => Set (V (K)),
           when Keyword_Marks => Set (V (K)) and then Is_Kw (K),
           when Logical => K > A and then V (K) in K_And | K_Or | K_Xor and then Is_Kw (K),
           when Relations =>
             K > A
               and then (V (K) in Equal | Not_Equal | Less | At_Most | Greater | At_Least
                           or else (Is_Kw (K, K_In) and then not Is_Kw (K - 1, K_Not))
                           or else (Is_Kw (K, K_Not) and then Is_Kw (K + 1, K_In))),
           when Sums => V (K) in Minus | Plus | Ampersand and then not Is_Unary (K, A),
           when Products => K > A and then (V (K) in Star | Slash or else Is_Kw (K, K_Mod) or else Is_Kw (K, K_Rem)),
           when If_Parts =>
             K > A
               and then Is_Kw (K)
               and then ((V (K) = K_Then and then V (K - 1) /= K_And)
                           or else V (K) = K_Elsif
                           or else (V (K) = K_Else and then V (K - 1) /= K_Or)),
           when Aspect_Parts =>
             Is_Kw (K, K_With)
               and then not (K + 1 < B and then V (K + 1) in K_Private | K_Record)
               and then not (Is_Kw (K + 1, K_Null) and then Is_Kw (K + 2, K_Record)),
           when Constraints =>
             (Is_Kw (K, K_Range) or else Is_Kw (K, K_Delta) or else Is_Kw (K, K_Digits) or else Is_Kw (K, K_Mod))
               and then V (K + 1) /= Box);

      No_Words : constant Word_Set := [others => False];

      --  The places in A .. B - 1, outside parentheses, that the search is for
      function Top (A, B : Integer; Search : Searches; Set : Word_Set := No_Words) return Places is
         R : Places (1 .. Integer'Max (0, B - A));
         N : Natural := 0;
         K : Integer := A;
      begin
         while K < B loop
            if Holds (K, A, B, Search, Set) then
               N := N + 1;
               R (N) := K;
            end if;
            K := (if V (K) in Open_Paren | Open_Bracket then Close (K) else K) + 1;
         end loop;
         return R (1 .. N);
      end Top;

      --  The first of them, or None
      function First (A, B : Integer; Search : Searches; Set : Word_Set := No_Words) return Integer is
         K : Integer := A;
      begin
         while K < B loop
            if Holds (K, A, B, Search, Set) then
               return K;
            end if;
            K := (if V (K) in Open_Paren | Open_Bracket then Close (K) else K) + 1;
         end loop;
         return None;
      end First;

      Commas      : constant Word_Set := [Comma => True, others => False];
      Arrows      : constant Word_Set := [Arrow => True, others => False];
      Colons      : constant Word_Set := [Colon => True, others => False];
      Assigns     : constant Word_Set := [Assign => True, others => False];
      Parentheses : constant Word_Set := [Open_Paren => True, others => False];
      Returns     : constant Word_Set := [K_Return => True, others => False];
      Withs       : constant Word_Set := [K_With => True, others => False];

      function Or_Else (K, Default : Integer) return Integer is (if K = None then Default else K);

      --  A blank between K - 1 and K inside a primary?
      function Has_Space (K : Integer) return Boolean is
         X : constant Words := V (K - 1);
         Y : constant Words := V (K);
      begin
         return
           not
             (X in Open_Paren | Open_Bracket | Dot | Tick | Power | Open_Label
                or else Y in Close_Paren | Close_Bracket | Comma | Semicolon | Dot | Tick | Power | Close_Label
                or else (X in Minus | Plus and then Is_Unary (K - 1, -1)));
      end Has_Space;

      --  Any expression
      function Expr (A, B : Integer) return Node;

      --  Parentheses A and E, and what is between them
      function Paren (A, E : Integer) return Node;

      --  Tokens in a row, which break only at and inside parentheses: names, calls, and all that has no layout of its
      --  own. An opening parenthesis with a blank ahead of it, as that of a call, may go to the next line.
      function Primary (A, B : Integer) return Node is
         M : constant Natural := Mark;
         K : Integer := A;
      begin
         while K < B loop
            if V (K) not in Open_Paren | Open_Bracket then
               if K > A and then Has_Space (K) then
                  Collect (Blank);
               end if;
               Collect (Atom (K));
            else
               declare
                  D : constant Node := Paren (K, Close (K));
               begin
                  if K = A or else not Has_Space (K) then
                     Collect (D);
                  else
                     Collect (Grouped (Collected (M) & Indented (2, May_Break & D)));
                  end if;
                  K := Close (K);
               end;
            end if;
            K := K + 1;
         end loop;
         return Collected (M);
      end Primary;

      function Operator_Length (K : Integer; Search : Searches) return Positive is
        (case Search is
           when Logical => (if Is_Kw (K + 1, K_Then) or else Is_Kw (K + 1, K_Else) then 2 else 1),
           when Relations => (if Is_Kw (K, K_Not) then 2 else 1),
           when others => 1);

      --  Operands joined by operators, broken before each operator
      function Chain (A, B : Integer; Cuts : Places; Search : Searches) return Node is
         M     : constant Natural := Mark;
         Front : constant Node := Expr (A, Cuts (1));
      begin
         for I in Cuts'Range loop
            declare
               K    : constant Integer := Cuts (I);
               N    : constant Positive := Operator_Length (K, Search);
               Stop : constant Integer := (if I = Cuts'Last then B else Cuts (I + 1));
            begin
               Collect (May_Break);
               Collect (Atom (K));
               Collect (Blank);
               if N = 2 then
                  Collect (Atom (K + 1));
                  Collect (Blank);
               end if;
               Collect (Expr (K + N, Stop));
            end;
         end loop;
         return Grouped (Front & Indented (2, Collected (M)));
      end Chain;

      --  A | B | C
      function Choices (A, B : Integer) return Node is
         Cuts : constant Places := Top (A, B, Marks, [Bar => True, others => False]);
         M    : constant Natural := Mark;
         From : Integer := A;
      begin
         if Cuts'Length = 0 then
            return Expr (A, B);
         end if;
         for K of Cuts loop
            Collect (Expr (From, K));
            Collect (May_Break);
            Collect (Atom (K));
            Collect (Blank);
            From := K + 1;
         end loop;
         Collect (Expr (From, B));
         return Grouped (Collected (M));
      end Choices;

      --  If broken, one line for each of its keywords
      function If_Expr (A, B : Integer) return Node is
         Cuts : constant Places := [A] & Top (A, B, If_Parts) & [B];
         M    : constant Natural := Mark;
      begin
         for I in 1 .. Cuts'Last - 1 loop
            if I > 1 then
               Collect (May_Break);
            end if;
            Collect (Atom (Cuts (I)));
            Collect (Blank);
            Collect (Indented (3, Expr (Cuts (I) + 1, Cuts (I + 1))));
         end loop;
         return Grouped (Collected (M));
      end If_Expr;

      --  If broken, one line for each `when`
      function Case_Expr (A, B : Integer) return Node is
         Is_At          : constant Integer := First (A, B, Keyword_Marks, [K_Is => True, others => False]);
         Whens          : constant Places := Top (A, B, Keyword_Marks, [K_When => True, others => False]);
         M              : constant Natural := Mark;
         Stop, Arrow_At : Integer;
      begin
         if Is_At in None | 0 or else Whens'Length = 0 then
            return Primary (A, B);
         end if;
         for I in Whens'Range loop
            Stop := (if I < Whens'Last then Whens (I + 1) else B);
            if V (Stop - 1) = Comma and then I < Whens'Last then
               Stop := Stop - 1;
            end if;
            Arrow_At := First (Whens (I), Stop, Marks, Arrows);
            Collect (May_Break);
            if Arrow_At = None then  --  not Ada, but no reason to give up
               Collect (Primary (Whens (I), Stop));
            else
               Collect
                 (Grouped
                    (List
                       ([Atom (Whens (I)),
                         Blank,
                         Choices (Whens (I) + 1, Arrow_At),
                         Blank,
                         Atom (Arrow_At),
                         Indented (2, May_Break & Expr (Arrow_At + 1, Stop))])));
            end if;
            if Stop < (if I < Whens'Last then Whens (I + 1) else B) then
               Collect (Atom (Stop));
            end if;
         end loop;
         declare
            Arms : constant Node := Collected (M);
         begin
            return Grouped (List ([Atom (A), Blank, Expr (A + 1, Is_At), Blank, Atom (Is_At), Indented (2, Arms)]));
         end;
      end Case_Expr;

      --  The operators are tried from the lowest precedence to the highest, which is the order of Searches (RM 4.5):
      --  logical, relational, the two dots of a range, adding, multiplying. The first kind that occurs outside
      --  parentheses splits the range. `**`, `abs` and `not` stay within a Primary.
      function Expr (A, B : Integer) return Node is

         function Split (Search : Searches; Set : Word_Set := No_Words) return Node is
            Cuts : constant Places := Top (A, B, Search, Set);
         begin
            return (if Cuts'Length = 0 or else Cuts (1) = A then Nothing else Chain (A, B, Cuts, Search));
         end Split;

         R : Node := Nothing;
         C : Integer;
      begin
         if B - A <= 0 then
            return Nothing;
         elsif B - A = 1 then
            return Atom (A);
         elsif Is_Kw (A, K_If) then
            return If_Expr (A, B);
         elsif Is_Kw (A, K_Case) then
            return Case_Expr (A, B);
         elsif Is_Kw (A, K_For) then
            C := First (A, B, Marks, Arrows);
            if C > 0 then
               return Grouped (List ([Primary (A, C), Blank, Atom (C), Indented (2, May_Break & Expr (C + 1, B))]));
            end if;
         end if;
         for Search in Logical .. Products loop
            if Search = Sums then
               R := Split (Marks, [Dots => True, others => False]);
               exit when R /= Nothing;
            end if;
            R := Split (Search);
            exit when R /= Nothing;
         end loop;
         return (if R = Nothing then Primary (A, B) else R);
      end Expr;

      --  Columns on one line, without comments
      function Flat_Length (A, B : Integer) return Natural is
         N : Natural := 0;
      begin
         for K in A .. B - 1 loop
            N := N + Length (K) + Boolean'Pos (K > A and then Has_Space (K));
         end loop;
         return N;
      end Flat_Length;

      --  Blanks behind texts of these lengths, so that what follows them lines up. Lengths below 0 do not count.
      --  None at all if the lengths differ by more than 20 columns, or for a Width below 56.
      function Paddings (Lengths : Places) return Places is
         Most, Least : Integer := None;
      begin
         for N of Lengths loop
            if N >= 0 then
               Most := Integer'Max (Most, N);
               Least := (if Least = None then N else Integer'Min (Least, N));
            end if;
         end loop;
         return
           [for I in Lengths'Range =>
              (if Lengths (I) < 0 or else Most - Least > 20 or else Width < 56 then 0 else Most - Lengths (I))];
      end Paddings;

      --  [in out] T [:= default]
      function Typed (A, B : Integer) return Node is
         C : constant Integer := First (A, B, Marks, Assigns);
      begin
         return
           (if C = None
            then Expr (A, B)
            else List ([Expr (A, C), Blank, Atom (C), Grouped (Indented (2, May_Break & Expr (C + 1, B)))]));
      end Typed;

      --  One element of a list in parentheses or of aspects: `A => X`, `A : T := X` or `X`. Mark_At is its arrow or
      --  colon, or None.
      function Element (A, B, Mark_At : Integer; Padding : Natural) return Node is
        (if Mark_At = None
         then Expr (A, B)
         elsif V (Mark_At) = Arrow
         then List
              ([Choices (A, Mark_At),
                Pad (Padding),
                Blank,
                Atom (Mark_At),
                Grouped (Indented (2, May_Break & Expr (Mark_At + 1, B)))])
         else List ([Primary (A, Mark_At), Pad (Padding), Blank, Atom (Mark_At), Blank, Typed (Mark_At + 1, B)]));

      --  Elements each on their own line, below the first one, if they do not fit on one. Their arrows or colons line
      --  up if all have one. More than five elements of at most two tokens, as in a table, fill the lines instead.
      function Paren (A, E : Integer) return Node is
         Separators : constant Word_Set := [Comma | Semicolon => True, others => False];
         Cuts       : constant Places := (if E <= A + 1 then [E] else Top (A + 1, E, Marks, Separators) & [E]);

         function From (I : Positive) return Integer is (if I = 1 then A + 1 else Cuts (I - 1) + 1);

         Mark_At : Places (Cuts'Range);
         Lengths : Places (Cuts'Range) := [others => 0];
         M       : Natural;
         Inside  : Node;
      begin
         if E = A + 1 then
            return Atom (A) & Atom (E);
         elsif Is_Kw (A + 1)
                 and then (V (A + 1) in K_If | K_Case | K_Declare
                             or else (V (A + 1) = K_For
                                        and then (Cuts'Length = 1
                                                    or else First
                                                      (A + 1,
                                                       E,
                                                       Keyword_Marks,
                                                       [K_Some | K_All => True, others => False])
                                                      /= None)))
         then
            return Grouped (List ([Atom (A), Aligned (Expr (A + 1, E)), Atom (E)]));
         end if;
         for I in Cuts'Range loop
            Mark_At (I) := First (From (I), Cuts (I), Marks, [Colon | Arrow => True, others => False]);
         end loop;
         if Cuts'Length > 1
              and then ((for all K of Mark_At => V (K) = Colon) or else (for all K of Mark_At => V (K) = Arrow))
         then
            Lengths := Paddings ([for I in Cuts'Range => Flat_Length (From (I), Mark_At (I))]);
         end if;
         declare
            Is_Plain : constant Boolean :=
              Cuts'Length > 5 and then (for all I in Cuts'Range => Cuts (I) - From (I) <= 2);
         begin
            M := Mark;
            for I in Cuts'Range loop
               if I > 1 and then not Is_Plain then
                  Collect (May_Break);
               end if;
               Collect
                 (Element (From (I), Cuts (I), Mark_At (I), Lengths (I))
                    & (if Cuts (I) < E then Atom (Cuts (I)) else Nothing));
            end loop;
            Inside := (if Is_Plain then Filled (M) else Collected (M));
         end;
         return Grouped (List ([Atom (A), Aligned (Inside), Atom (E)]));
      end Paren;

      ---------------------------------------------------------------
      --  Lines: declarations, simple statements, heads of blocks --
      ---------------------------------------------------------------

      --  with A => X, B
      function Aspects (A, B : Integer) return Node is
         Cuts : constant Places := Top (A + 1, B, Marks, Commas) & [B];

         function From (I : Positive) return Integer is (if I = 1 then A + 1 else Cuts (I - 1) + 1);

         Mark_At : constant Places := [for I in Cuts'Range => First (From (I), Cuts (I), Marks, Arrows)];
         Lengths : constant Places :=
           Paddings
             ([for I in Cuts'Range => (if Mark_At (I) = None then None else Flat_Length (From (I), Mark_At (I)))]);
         M       : constant Natural := Mark;
      begin
         for I in Cuts'Range loop
            if I > 1 then
               Collect (May_Break);
            end if;
            Collect
              (Element (From (I), Cuts (I), Mark_At (I), Lengths (I))
                 & (if Cuts (I) < B then Atom (Cuts (I)) else Nothing));
         end loop;
         declare
            Inside : constant Node := Collected (M);
         begin
            return Grouped (List ([Atom (A), Blank, Aligned (Inside)]));
         end;
      end Aspects;

      --  The `with` of the aspects in A .. E - 1, or None. `raise X with "text"` is a message, not an aspect.
      function Aspects_At (A, E : Integer) return Integer is
         Cuts : constant Places := Top (A + 1, E, Aspect_Parts);
      begin
         return (if Cuts'Length > 0 and then V (A) /= K_Raise then Cuts (Cuts'Last) else None);
      end Aspects_At;

      --  What follows `is` or `renames` in a profile
      function Completion (A, E : Integer) return Node is
         P : constant Integer := (if Is_Kw (A, K_New) then First (A, E, Marks, Parentheses) else None);
      begin
         if not Is_Kw (A, K_New) then
            return Expr (A, E);
         elsif P = None then
            return Primary (A, E);
         else
            return
              Grouped
                (List
                   ([Primary (A, P),
                     Indented (2, May_Break & Paren (P, Close (P))),
                     (if Close (P) + 1 < E then Blank & Primary (Close (P) + 1, E) else Nothing)]));
         end if;
      end Completion;

      --  A subprogram's profile, perhaps completed by `is (expr)`, `is new G (...)`,
      --  `is <>` or `renames X`. With Open, the lines of the profile belong to the group around it, so that they break
      --  together with the `is` of a body.
      function Profile (A, M : Integer; Open : Boolean := False) return Node is
         Aspect : constant Integer :=
           Or_Else (First ((if Is_Kw (A + 1, K_With) then A + 2 else A + 1), M, Keyword_Marks, Withs), M);
         C      : constant Integer :=
           Or_Else (First (A, Aspect, Keyword_Marks, [K_Is | K_Renames => True, others => False]), Aspect);
         R      : constant Integer := Or_Else (First (A, C, Keyword_Marks, Returns), C);
         P      : constant Integer := First (A, R, Marks, Parentheses);
         Parts  : Node := Primary (A, Or_Else (P, R));
      begin
         if P /= None then
            Parts :=
              List
                ([Parts,
                  Indented (2, May_Break & Paren (P, Close (P))),
                  (if Close (P) + 1 < R then Blank & Primary (Close (P) + 1, R) else Nothing)]);
         end if;
         if R < C then
            Parts :=
              Parts & Indented ((if P = None then 2 else 3), List ([May_Break, Atom (R), Blank, Expr (R + 1, C)]));
         end if;
         return
           (if C >= Aspect
            then (if Open then Parts else Grouped (Parts))
            else Grouped
                 (List ([Grouped (Parts), Blank, Atom (C), Indented (2, May_Break & Completion (C + 1, Aspect))])));
      end Profile;

      --  A, B, C: as many on a line as fit
      function Names (A, B : Integer) return Node is
         Cuts : constant Places := Top (A, B, Marks, Commas) & [B];
         M    : constant Natural := Mark;
      begin
         for I in Cuts'Range loop
            Collect
              (Primary ((if I = 1 then A else Cuts (I - 1) + 1), Cuts (I))
                 & (if Cuts (I) < B then Atom (Cuts (I)) else Nothing));
         end loop;
         return (if Cuts'Length > 1 then Grouped (Filled (M)) else Collected (M));
      end Names;

      --  Keeps `range A .. B` and `array (...) of T` together
      function Type_Definition (A, B : Integer) return Node is
         Cuts  : constant Places := Top (A, B, Constraints);
         M     : constant Natural := Mark;
         Front : Node;

         function Constraint (I : Positive) return Node is
           (List ([Atom (Cuts (I)), Blank, Expr (Cuts (I) + 1, (if I = Cuts'Last then B else Cuts (I + 1)))]));
      begin
         if Cuts'Length = 0 then
            return (if Is_Kw (A) then Primary (A, B) else Expr (A, B));
         end if;
         Front := (if Cuts (1) = A then Constraint (1) else Primary (A, Cuts (1)));
         for I in (if Cuts (1) = A then 2 else 1) .. Cuts'Last loop
            Collect (May_Break);
            Collect (Constraint (I));
         end loop;
         declare
            Rest : constant Node := Collected (M);
         begin
            return Grouped (Front & Indented (2, Rest));
         end;
      end Type_Definition;

      --  A declaration or simple statement without aspects and semicolon. Padding goes ahead of its colon.
      function Main_Part (A, M : Integer; Padding : Natural) return Node is
         Assigned, Colon_At, Renamed, C : Integer;

         function Left (Stop : Integer) return Node is
           (if Colon_At = None
            then Primary (A, Stop)
            else List
                 ([Names (A, Colon_At),
                   Pad (Padding, Always => True),
                   Blank,
                   Atom (Colon_At),
                   (if Colon_At + 1 < Stop then Blank & Type_Definition (Colon_At + 1, Stop) else Nothing)]));
      begin
         if Is_Kw (A) then
            case V (A) is
               when K_Package | K_Type | K_Subtype | K_For | K_Task | K_Protected =>
                  C := First (A, M, Keyword_Marks, [K_Is | K_Renames | K_Use => True, others => False]);
                  if C = None or else C + 1 >= M then
                     return Primary (A, M);
                  elsif Is_Kw (C + 1, K_New) and then V (A) = K_Package then
                     declare
                        P         : constant Integer := First (C, M, Marks, Parentheses);
                        Head      : constant Node := List ([Primary (A, C + 1), Blank, Atom (C + 1)]);
                        Unit      : constant Node := Primary (C + 2, Or_Else (P, M));
                        Rest      : constant Node :=
                          (if P = None then Nothing else Indented (2, May_Break & Paren (P, Close (P))));
                        Body_Part : constant Node := List ([Unit, Rest]);
                     begin
                        return
                          Grouped
                            (Choice
                               (Head     => List ([Head, Blank, Unit]),
                                Together => List ([Head, Blank, Unit, Rest]),
                                Apart    => List ([Head, Indented (2, List ([Hard_Line, Unit, Rest]))]),
                                Broken   => Nodes.Data (Body_Part).Broken));
                     end;
                  end if;
                  return Grouped (Primary (A, C + 1) & Indented (2, May_Break & Type_Definition (C + 1, M)));
               when K_Return | K_Delay =>
                  C := A + 1;
                  while Is_Kw (C, K_Until) loop
                     C := C + 1;
                  end loop;
                  return
                    (if C < M
                     then Grouped (Primary (A, C) & Indented (2, May_Break & Expr (C, M)))
                     else Primary (A, M));
               when K_Exit | K_Raise =>
                  C := First (A, M, Keyword_Marks, [K_When | K_With => True, others => False]);
                  return
                    (if C = None
                     then Primary (A, M)
                     else Grouped
                          (Primary (A, C) & Indented (2, List ([May_Break, Atom (C), Blank, Expr (C + 1, M)]))));
               when K_When =>
                  return Primary (A, M);
               when others =>
                  null;
            end case;
         end if;
         Assigned := First (A, M, Marks, Assigns);
         Colon_At := First (A, Or_Else (Assigned, M), Marks, Colons);
         Renamed := First (A, M, Keyword_Marks, [K_Renames => True, others => False]);
         if Assigned /= None then
            return
              Grouped
                (List
                   ([Grouped (Left (Assigned)),
                     Blank,
                     Atom (Assigned),
                     Indented (2, May_Break & Expr (Assigned + 1, M))]));
         elsif Renamed /= None then
            return
              Grouped (Left (Renamed) & Indented (2, List ([May_Break, Atom (Renamed), Blank, Expr (Renamed + 1, M)])));
         else
            return (if Colon_At = None then Expr (A, M) else Grouped (Left (M)));
         end if;
      end Main_Part;

      --  The same with its aspects
      function Declaration (A, E : Integer; Is_Subprogram : Boolean := False; Padding : Natural := 0) return Node is
         Aspect : constant Integer := Aspects_At (A, E);
         M      : constant Integer := Or_Else (Aspect, E);
         Main   : constant Node := (if Is_Subprogram then Profile (A, M) else Main_Part (A, M, Padding));
      begin
         return (if Aspect = None then Main else Grouped (Main & Indented (2, May_Break & Aspects (Aspect, E))));
      end Declaration;

      --  Up to the word loop, which is K
      function For_Head (A, K : Integer) return Node is
         C : constant Integer := First (A, K, Keyword_Marks, [K_In | K_Of => True, others => False]);
      begin
         return
           (if C = None
            then Primary (A, K)
            else Grouped
                 (Primary (A, C + 1)
                    & Indented
                      (2,
                       May_Break
                         & (if Is_Kw (C + 1, K_Reverse)
                            then List ([Atom (C + 1), Blank, Expr (C + 2, K)])
                            else Expr (C + 1, K)))));
      end For_Head;

      --  A line of an item (Syntax.Part), told apart by its first and last tokens. The comments ahead of A and behind
      --  B - 1 are missing: Line adds the latter, Block or Parts_Of the former.
      function Content (A, B : Integer; Padding : Natural) return Node is
         E             : constant Integer := (if V (B - 1) = Semicolon then B - 1 else B);
         Tail          : constant Node := (if E < B then Atom (E) else Nothing);
         W             : constant Words := V (A);
         Is_Subprogram : constant Boolean :=
           (W in K_Procedure | K_Function | K_Entry | K_Accept | K_Overriding and then Is_Kw (A))
             or else (Is_Kw (A, K_Not) and then Is_Kw (A + 1, K_Overriding))
             or else (Is_Kw (A, K_With)
                        and then Is_Kw (A + 1)
                        and then V (A + 1) in K_Procedure | K_Function | K_Package);
         K             : Integer;
      begin
         if E = A then
            return Tail;
         end if;
         if (W in K_With | K_Use or else (W in K_Limited | K_Private and then Is_Kw (A + 1, K_With)))
              and then not Is_Subprogram
         then
            K := A;
            declare
               M    : constant Natural := Mark;
               Head : Node := Nothing;
            begin
               while Is_Kw (K) loop
                  Head := (if K > A then List ([Head, Blank, Atom (K)]) else Atom (K));
                  K := K + 1;
               end loop;
               declare
                  Cuts : constant Places := Top (K, E, Marks, Commas) & [E];
               begin
                  for I in Cuts'Range loop
                     Collect
                       (Primary ((if I = 1 then K else Cuts (I - 1) + 1), Cuts (I))
                          & (if Cuts (I) < E then Atom (Cuts (I)) else Nothing));
                  end loop;
               end;
               declare
                  Units : constant Node := Filled (M);
               begin
                  return Grouped (List ([Head, Blank, Aligned (Units)])) & Tail;
               end;
            end;
         end if;

         --  A head of a block ends in a keyword.
         if E = B and then Is_Kw (E - 1) and then V (E - 1) in K_Is | K_Then | K_Loop | K_Do | K_Record then
            K := E - 1;
            if K = A then
               return Atom (A);
            elsif W in K_If | K_Elsif | K_While then
               return Grouped (List ([Atom (A), Blank, Aligned (Expr (A + 1, K)), May_Break, Atom (K)]));
            elsif Is_Kw (K, K_Record) then
               --  The word with ahead of it belongs to an extension, not to aspects.
               return List ([Main_Part (A, K, 0), Blank, Atom (K)]);
            elsif W = K_Case then
               return Grouped (List ([Atom (A), Blank, Aligned (Expr (A + 1, K)), May_Break, Atom (K)]));
            elsif V (A + 1) = Colon and then Kind_At (S, A) = Identifier and then not Is_Subprogram then
               return Grouped (List ([Primary (A, K), May_Break, Atom (K)]));
            elsif Is_Kw (A, K_For) or else Is_Kw (A, K_Loop) then
               return Grouped (List ([For_Head (A, K), May_Break, Atom (K)]));
            end if;
            declare
               Aspect : constant Integer := Aspects_At (A, K);
               Break  : constant Node := (if W = K_Package then Hard_Line else May_Break);
            begin
               if Aspect = None then
                  return
                    Grouped
                      (List
                         ([(if Is_Subprogram then Profile (A, K, Open => True) else Primary (A, K)),
                           May_Break,
                           Atom (K)]));
               else
                  return
                    Grouped
                      (List
                         ([(if Is_Subprogram then Profile (A, K) else Primary (A, Aspect)),
                           Indented (2, Break & Aspects (Aspect, K)),
                           Break,
                           Atom (K)]));
               end if;
            end;
         end if;
         if W = K_When and then V (B - 1) = Arrow then
            return Grouped (List ([Atom (A), Blank, Aligned (Choices (A + 1, B - 1)), Blank, Atom (B - 1)]));
         elsif Is_Kw (A, K_End) then
            return Primary (A, E) & Tail;
         else
            return Declaration (A, E, Is_Subprogram, Padding) & Tail;
         end if;
      end Content;

      function Line (A, B : Integer; Padding : Natural := 0) return Node is
         Lead  : constant Integer := Skip_Lead;
         Trail : constant Integer := Skip_Trail;
         D     : Node;
      begin
         Skip_Lead := A;
         Skip_Trail := B - 1;
         D := Content (A, B, Padding);
         Skip_Lead := Lead;
         Skip_Trail := Trail;
         return D & Notes_Of (S.List.Data (B - 1).Trail, Own => False);
      end Line;

      ------------
      --  Blocks --
      ------------

      Pads : Places (1 .. T.Items.Count) := [others => 0];  --  blanks ahead of the colon of a declaration

      --  Sets Pads for the list of items that begins with First, so that colons of declarations line up as long as
      --  no empty line, no comment ahead of one of them and no other item is between them; comments behind them do not
      --  matter. While a run is collected, Pads holds the lengths up to the colons; Flush turns them into blanks.
      procedure Align_Colons (First : Natural) is
         From  : Natural := 0;  --  a run of declarations without anything between them
         Count : Natural := 0;

         procedure Flush is
            I : Natural := From;
         begin
            if Count > 1 then
               declare
                  Lengths : Places (1 .. Count);
               begin
                  for N of Lengths loop
                     N := Pads (I);
                     I := T.Items.Data (I).Next;
                  end loop;
                  I := From;
                  for N of Paddings (Lengths) loop
                     Pads (I) := N;
                     I := T.Items.Data (I).Next;
                  end loop;
               end;
            elsif Count = 1 then
               Pads (From) := 0;
            end if;
            Count := 0;
         end Flush;

         I : Natural := First;
         K : Integer;
      begin
         while I /= 0 loop
            K := T.Items.Data (I).A;
            if T.Items.Data (I).Kind /= Plain or else Kind_At (S, K) /= Identifier then
               Flush;
            else
               if S.List.Data (K).Blank or else not Is_Empty (S.List.Data (K).Lead) then
                  Flush;
               end if;
               while Kind_At (S, K) = Identifier and then V (K + 1) = Comma loop
                  K := K + 2;
               end loop;
               if Kind_At (S, K) = Identifier and then V (K + 1) = Colon then
                  if Count = 0 then
                     From := I;
                  end if;
                  Count := Count + 1;
                  Pads (I) := Flat_Length (T.Items.Data (I).A, K + 1);
               else
                  Flush;
               end if;
            end if;
            I := T.Items.Data (I).Next;
         end loop;
         Flush;
      end Align_Colons;

      --  The new line ahead of K and its comments, with an empty line if there was one (or more)
      function Break_Before (K : Integer) return Node is
         X : Tokens.Token renames S.List.Data (K);
      begin
         return
           (if (if Is_Empty (X.Lead) then X.Blank else S.Comments.Data (X.Lead.First).Blank)
            then Blank_Line
            else Hard_Line);
      end Break_Before;

      --  Between the comments of K and K itself
      function Break_Behind (K : Integer) return Node is
        (if S.List.Data (K).Gap_Blank then Blank_Line else Hard_Line);

      --  A list of items, each on lines of its own. Is_First: at the beginning of the text, without a line break ahead
      function Block (First : Natural; Is_First : Boolean) return Node;

      --  Item I, without the comments ahead of its first line
      function Parts_Of (I : Positive) return Node is
         M : constant Natural := Mark;
         P : Natural := T.Items.Data (I).Parts;

         function Wrapped (By : Natural; D : Node) return Node is (if By = 0 then D else Indented (Step * By, D));
      begin
         while P /= 0 loop
            declare
               X : constant Part := T.Parts.Data (P);
               A : constant Integer := X.Line.First;
            begin
               if X.Is_List then
                  if X.First /= 0 then
                     Collect (Indented (Step * X.Indent, Block (X.First, False)));
                  end if;
               elsif P = T.Items.Data (I).Parts then
                  Collect (Line (A, X.Line.Last, Pads (I)));
               elsif Is_Empty (S.List.Data (A).Lead) then
                  Collect (Wrapped (X.Indent, Break_Before (A) & Line (A, X.Line.Last)));
               else
                  --  Comments ahead of `end`, `else`, `private`, ... belong to the
                  --  block above when they are indented deeper.
                  declare
                     Lead     : constant Slice := S.List.Data (A).Lead;
                     Is_Inner : constant Boolean := S.Comments.Data (Lead.First).Column > S.List.Data (A).Column;
                  begin
                     Collect
                       (Wrapped
                          (X.Indent,
                           List
                             ([Indented ((if Is_Inner then Step else 0), Break_Before (A) & Notes_Of (Lead)),
                               Break_Behind (A),
                               Line (A, X.Line.Last)])));
                  end;
               end if;
               P := X.Next;
            end;
         end loop;
         return Collected (M);
      end Parts_Of;

      function Block (First : Natural; Is_First : Boolean) return Node is
         M : constant Natural := Mark;
         I : Natural := First;
         K : Integer;
      begin
         Align_Colons (First);
         while I /= 0 loop
            K := (if T.Items.Data (I).Start >= 0 then T.Items.Data (I).Start else T.Items.Data (I).A);
            if not (Is_First and then I = First) then
               Collect (Break_Before (K));
            end if;
            if not Is_Empty (S.List.Data (K).Lead) then
               Collect (Notes_Of (S.List.Data (K).Lead));
               Collect (Break_Behind (K));
            end if;
            Collect (Parts_Of (I));
            I := T.Items.Data (I).Next;
         end loop;
         return Collected (M);
      end Block;

      Whole : Node := Block (T.First, True);
   begin
      if not Is_Empty (S.Tail) then
         Whole :=
           List
             ([Whole,
               (if S.Comments.Data (S.Tail.First).Blank then Blank_Line elsif T.First /= 0 then Hard_Line else Nothing),
               Notes_Of (S.Tail)]);
      end if;
      return Whole;
   end Document_Of;

   --------------------------------
   --  From the document to edits --
   --------------------------------

   --  A word of a comment
   type Word is record
      From, To, At_Unit, Length : Natural;
      Is_Mark                   : Boolean;
   end record;
   package Word_Lists is new Growing (Word);

   type Paragraph is record
      First, Last : Natural;  --  words First .. Last - 1; none if it keeps its text
      Comment     : Natural;
      Blank       : Boolean;
   end record;
   package Paragraph_Lists is new Growing (Paragraph);

   --  Printing does not call itself but keeps what is still to be laid out on a stack, the next one on top. So it can
   --  look at what will follow; see Rest.
   type Frame is record
      Indent    : Natural;
      Is_Broken : Boolean;
      Doc       : Node;
      Separator : Natural := 0;  --  of a Fill: not the list, but the gap ahead of this part
   end record;
   package Frame_Lists is new Growing (Frame);

   --  Only used during Print; they are here so that their memory is used again.
   Frames        : Frame_Lists.List;
   Comment_Words : Word_Lists.List;
   Paragraphs    : Paragraph_Lists.List;

   --  A word that starts an item of a list, so it may never begin a line by accident: - * + and U+2022, and one or two
   --  letters or digits with a point or parenthesis behind them, as in 1. or (a)
   function Is_List_Mark (W : String) return Boolean is
      A : constant Integer := W'First + Boolean'Pos (W (W'First) = '(');
   begin
      return
        W = "-"
          or else W = "*"
          or else W = "+"
          or else W = Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A2#)
          or else  --  •
          (W'Last - A in 1 .. 2
             and then W (W'Last) in '.' | ')'
             and then (for all I in A .. W'Last - 1 => W (I) in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_'));
   end Is_List_Mark;

   --  Goes through the document once and writes the edits. White space is not written when a node asks for it, but kept
   --  until the next piece of text: a later line break replaces what was waiting, so no line ends in blanks. Then the
   --  gap between the two pieces is compared with that in the text, and only a difference becomes an edit.
   --
   --  Whether a Group breaks is decided once, when it comes off the stack: it stays on the line if its parts fit up to
   --  Width together with what follows up to the next possible break (Rest). If it does not, all Lines directly in it
   --  break, and the groups in it are decided later, each from the column where it then begins.
   --  A comment always ends its line, whatever the group says: Must_Break makes the next token begin a new one.
   procedure Print (T : Syntax.Tree; Whole : Node; Width : Positive; Keep : Integer; Result : in out Edits) is
      S : Source renames T.Source;

      Column      : Natural := 0;  --  of the next piece of text, with the white space that waits
      Line_Column : Natural := 0;  --  where the line starts
      Must_Break  : Boolean := False;  --  after a comment
      Is_Fresh    : Boolean := True;  --  nothing on the line yet

      --  White space that waits for the next piece of text: line breaks, blanks, and
      --  perhaps the start of a comment line
      Breaks, Blanks : Natural := 0;
      Dashes         : Boolean := False;

      Done, Done_Unit : Natural := 0;  --  so far the text is laid out
      Any             : Boolean := False;

      procedure Insert (C : Character) is
      begin
         Character_Lists.Append (Result.Inserted, C);
      end Insert;

      --  An edit whose text has just been inserted, from Text on
      procedure Edit_To (From, To, From_Unit, To_Unit, Text : Natural) is
      begin
         Edit_Lists.Append (Result.List, (From, To, From_Unit, To_Unit, Text, Result.Inserted.Count - Text));
      end Edit_To;

      --  Replaces the white space from Done to To, and the dashes of a comment line in it, by what waits; not if it is
      --  the same, or if it holds Keep and a line break
      procedure Gap (To, To_Unit : Natural) is
         Length : constant Natural := Breaks + Blanks + (if Dashes then 4 else 0);
         Start  : constant Natural := Result.Inserted.Count;

         function Is_Same return Boolean is
           (To - Done = Length
              and then (for all I in 1 .. Breaks => S.Text (Done + I) = ASCII.LF)
              and then (for all I in Breaks + 1 .. Breaks + Blanks => S.Text (Done + I) = ' ')
              and then (not Dashes or else S.Text (To - 3 .. To) = "--  "));
      begin
         if Is_Same
              or else (Keep >= Done_Unit
                         and then Keep < To_Unit
                         and then (for some I in Done + 1 .. To => S.Text (I) = ASCII.LF))
         then
            return;
         end if;
         for I in 1 .. Breaks loop
            Insert (ASCII.LF);
         end loop;
         for I in 1 .. Blanks loop
            Insert (' ');
         end loop;
         if Dashes then
            for C of String'("--  ") loop
               Insert (C);
            end loop;
         end if;
         Edit_To (Done, To, Done_Unit, To_Unit, Start);
      end Gap;

      procedure New_Line (Indent : Natural; Is_Blank : Boolean := False) is
      begin
         Breaks := (if Is_Blank then 2 else 1);
         Blanks := Indent;
         Dashes := False;
         Column := Indent;
         Line_Column := Indent;
         Must_Break := False;
         Is_Fresh := True;
      end New_Line;

      procedure Skip (N : Natural) is
      begin
         Blanks := Blanks + N;
         Column := Column + N;
      end Skip;

      --  The piece of text From .. To - 1, with the gap ahead of it. The text itself changes only if it is a keyword.
      procedure Emit (From, To, At_Unit, Length : Natural; Is_Keyword : Boolean := False; Word : Words := No_Word) is
      begin
         if not Any then
            Breaks := 0;
         end if;
         Gap (From, At_Unit);
         if Is_Keyword and then S.Text (From + 1 .. To) /= Image (Word) then
            declare
               Start : constant Natural := Result.Inserted.Count;
            begin
               for C of Image (Word) loop
                  Insert (C);
               end loop;
               Edit_To (From, To, At_Unit, At_Unit + Length, Start);
            end;
         end if;
         Done := To;
         Done_Unit := At_Unit + Length;
         Any := True;
         Breaks := 0;
         Blanks := 0;
         Dashes := False;
         Column := Column + Length;
         Is_Fresh := False;
      end Emit;

      --  The width of what follows on the stack up to its next possible line break. This much has to stand on the same
      --  line as what is being decided. Without_Next leaves out the topmost frame.
      function Rest (Without_Next : Boolean := False) return Natural is
         N : Natural := 0;
         R : Reach;
      begin
         for I in reverse 0 .. Frames.Count - 1 - Boolean'Pos (Without_Next) loop
            declare
               F : Frame renames Frames.Data (I);
               D : Description renames Nodes.Data (F.Doc);
            begin
               R :=
                 (if F.Separator > 0
                  then (Nodes.Data (Documents.Parts.Data (D.A)).Width, True)
                  elsif F.Is_Broken
                  then D.When_Broken
                  else D.When_Flat);
               N := Add (N, R.Width);
               exit when R.Stops;
            end;
         end loop;
         return N;
      end Rest;

      procedure Push (Indent : Natural; Is_Broken : Boolean; Doc : Node; Separator : Natural := 0) is
      begin
         Frame_Lists.Append (Frames, (Indent, Is_Broken, Doc, Separator));
      end Push;

      procedure Push_Parts (Indent : Natural; Is_Broken : Boolean; D : Description) is
      begin
         for I in reverse D.A .. D.B - 1 loop
            Push (Indent, Is_Broken, Documents.Parts.Data (I));
         end loop;
      end Push_Parts;

      --  Splits comments L into Paragraphs and Comment_Words, and joins lines of prose. A paragraph ends ahead of an
      --  empty line, a verbatim comment, and a line that begins with the mark of a list.
      procedure Read_Paragraphs (L : Slice) is
      begin
         Word_Lists.Clear (Comment_Words);
         Paragraph_Lists.Clear (Paragraphs);
         for I in L.First .. L.Last - 1 loop
            declare
               C                 : Comment renames S.Comments.Data (I);
               From              : constant Natural := Comment_Words.Count;
               K                 : Natural := C.From + 3;  --  behind the dashes, in S.Text
               U                 : Natural := C.At_Unit + 2;
               Start, Start_Unit : Natural;
            begin
               if not C.Verbatim then
                  while K <= C.To loop
                     if Unicode_Text.Space_At (S.Text.all, K) > 0 then
                        K := K + Unicode_Text.Space_At (S.Text.all, K);
                        U := U + 1;  --  white space has one unit
                     else
                        Start := K;
                        Start_Unit := U;
                        while K <= C.To and then Unicode_Text.Space_At (S.Text.all, K) = 0 loop
                           U := U + Unicode_Text.Units (S.Text (K));
                           K := K + 1;
                        end loop;
                        Word_Lists.Append
                          (Comment_Words,
                           (Start - 1, K - 1, Start_Unit, U - Start_Unit, Is_List_Mark (S.Text (Start .. K - 1))));
                     end if;
                  end loop;
               end if;
               if not C.Verbatim
                    and then Paragraphs.Count > 0
                    and then not C.Blank
                    and then Paragraphs.Data (Paragraphs.Count - 1).Last > Paragraphs.Data (Paragraphs.Count - 1).First
                    and then not Comment_Words.Data (From).Is_Mark
               then
                  Paragraphs.Data (Paragraphs.Count - 1).Last := Comment_Words.Count;
               else
                  Paragraph_Lists.Append (Paragraphs, (From, Comment_Words.Count, I, C.Blank));
               end if;
            end;
         end loop;
      end Read_Paragraphs;

      --  With Own on lines of their own, indented by Base. Otherwise behind the code if there is one paragraph that
      --  fits there, else on the next line, Hang columns to the right of where this one starts. Tokens takes comments
      --  that hang this way as trailing ones again.
      procedure Print_Comments (L : Slice; Own : Boolean; Base : Natural) is
         Indent    : Natural := Base;
         Is_Inline : Boolean := False;
         Limit     : Natural;
         Start     : Natural;  --  Line_Column behind the comments
      begin
         Read_Paragraphs (L);
         if Own then
            if not Is_Fresh then
               New_Line (Base);
            end if;
         else
            declare
               P      : Paragraph renames Paragraphs.Data (0);
               Length : Natural := 3;
            begin
               if P.First = P.Last then
                  Length := S.Comments.Data (P.Comment).Length;
               else
                  for I in P.First .. P.Last - 1 loop
                     Length := Length + 1 + Comment_Words.Data (I).Length;
                  end loop;
               end if;
               if Paragraphs.Count = 1 and then not Is_Fresh and then Column + 2 + Length <= Width then
                  Breaks := 0;
                  Blanks := 2;
                  Dashes := False;
                  Column := Column + 2;
                  Indent := Column;
                  Is_Inline := True;
               else
                  Start := Line_Column;
                  Indent := Line_Column + Hang;
                  New_Line (Indent);
                  Line_Column := Start;
               end if;
            end;
         end if;
         Limit := (if Is_Inline then Endless else Natural'Min (Width, Natural'Max (Comment_Max, Indent + 30)));
         Start := (if Own then Indent else Line_Column);
         for I in 0 .. Paragraphs.Count - 1 loop
            declare
               P : Paragraph renames Paragraphs.Data (I);
               C : Comment renames S.Comments.Data (P.Comment);
            begin
               if I > 0 then
                  New_Line (Indent, Own and then P.Blank);
               end if;
               if P.First = P.Last then
                  Emit (C.From, C.To, C.At_Unit, C.Length);
               else
                  Emit (C.From, C.From + 2, C.At_Unit, 2);
                  Skip (2);
                  for J in P.First .. P.Last - 1 loop
                     declare
                        W    : Word renames Comment_Words.Data (J);
                        Need : Natural := W.Length;  --  with the marks behind it, which have to stay on its line
                     begin
                        if J > P.First then
                           --  A mark of a list must not start a line, or it would
                           --  become one on the next pass.
                           for Q in J + 1 .. P.Last - 1 loop
                              exit when not Comment_Words.Data (Q).Is_Mark;
                              Need := Need + 1 + Comment_Words.Data (Q).Length;
                           end loop;
                           if not W.Is_Mark and then Column + 1 + Need > Limit then
                              Breaks := 1;
                              Blanks := Indent;
                              Dashes := True;
                              Column := Indent + 4;
                           else
                              Skip (1);
                           end if;
                        end if;
                        Emit (W.From, W.To, W.At_Unit, W.Length);
                     end;
                  end loop;
               end if;
            end;
         end loop;
         Line_Column := Start;
         Must_Break := True;
      end Print_Comments;

      F : Frame;
   begin
      Frame_Lists.Clear (Frames);
      Push (0, True, Whole);
      while Frames.Count > 0 loop
         Frames.Count := Frames.Count - 1;
         F := Frames.Data (Frames.Count);
         declare
            D : Description renames Nodes.Data (F.Doc);
         begin
            case D.Kind is
               when Sequence =>
                  Push_Parts (F.Indent, F.Is_Broken, D);
               when Space =>
                  if not Must_Break and then not Is_Fresh then
                     Skip (1);
                  end if;
               when Atom =>
                  if Must_Break then
                     New_Line (F.Indent);
                  end if;
                  declare
                     X : Tokens.Token renames S.List.Data (D.A);
                  begin
                     Emit (X.From, X.To, X.At_Unit, X.Length, X.Kind = Keyword, X.Word);
                  end;
               when Line =>
                  if F.Is_Broken or else D.Is_Hard then
                     if not Is_Fresh or else D.Is_Hard then
                        New_Line (F.Indent, D.Is_Blank);
                     end if;
                  elsif not Must_Break and then not Is_Fresh then
                     Skip (1);
                  end if;
               when Indent =>
                  Push_Parts (F.Indent + D.By, F.Is_Broken, D);
               when Align =>
                  Push_Parts ((if Must_Break then F.Indent else Column), F.Is_Broken, D);
               when Padding =>
                  if F.Is_Broken or else D.Always then
                     Skip (D.A);
                  end if;
               when Group =>
                  Push_Parts (F.Indent, not (D.Inner < Endless and then Add (Column + D.Inner, Rest) <= Width), D);
               when Either =>
                  Push
                    (F.Indent,
                     F.Is_Broken,
                     Documents.Parts.Data
                       (if Column + Nodes.Data (Documents.Parts.Data (D.A)).Width <= Width then D.A + 1 else D.A + 2));
               when Fill =>
                  --  First the parts go on the stack, and ahead of each but the first a frame for the gap. That frame
                  --  then breaks the line only if the next part does not fit.
                  if F.Separator = 0 then
                     for I in reverse D.A .. D.B - 1 loop
                        Push (F.Indent, False, Documents.Parts.Data (I));
                        if I > D.A then
                           Push (F.Indent, F.Is_Broken, F.Doc, I - D.A);
                        end if;
                     end loop;
                  else
                     declare
                        W : constant Natural := Nodes.Data (Documents.Parts.Data (D.A + F.Separator)).Width;
                     begin
                        if Must_Break
                             or else W >= Endless
                             or else Add
                               (Column + 1 + W,
                                (if D.A + F.Separator = D.B - 1 then Rest (Without_Next => True) else 0))
                               > Width
                        then
                           New_Line (F.Indent);
                        else
                           Skip (1);
                        end if;
                     end;
                  end if;
               when Notes =>
                  Print_Comments ((D.A, D.B), D.Is_Own, F.Indent);
            end case;
         end;
      end loop;
      Breaks := Boolean'Pos (Any);  --  one line feed ends the text, unless it is empty
      Blanks := 0;
      Dashes := False;
      Gap (S.Text'Length, S.Units);
   end Print;

   procedure Format (T : in out Syntax.Tree; Width : Integer; Keep : Integer; Result : in out Edits) is
      W : constant Positive := Integer'Max (Narrowest, Width);
   begin
      Edit_Lists.Clear (Result.List);
      Character_Lists.Clear (Result.Inserted);
      Reset;
      Print (T, Document_Of (T, W), W, Keep, Result);
   end Format;

end Layout;
