--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Handling;
with Ada.Unchecked_Deallocation;
with Unicode_Text;
use Unicode_Text;

package body Tokens is

   procedure Free is new Ada.Unchecked_Deallocation (String, Text_Access);

   subtype Digit is Character range '0' .. '9';
   subtype Continuation is Character range Character'Val (16#80#) .. Character'Val (16#BF#);

   --  What JavaScript's \w is, and what an identifier may hold besides: everything from
   --  U+00C0 on
   function Is_Word (C : Character) return Boolean is (C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_') with Inline;
   function Is_Wide (C : Character) return Boolean is (C >= Character'Val (16#C3#)) with Inline;

   --------------
   --  Keywords --
   --------------

   Max_Word : constant := 12;  --  synchronized
   type Spelling is record
      Text   : String (1 .. Max_Word);
      Length : Natural := 0;
   end record;
   Spellings : array (Keywords) of Spelling;

   type Hash is mod 512;
   Places : array (Hash) of Words := [others => No_Word];

   function Hash_Of (S : String) return Hash is
      H : Hash := 0;
   begin
      for C of S loop
         H := H * 7 + Character'Pos (C);
      end loop;
      return H;
   end Hash_Of;

   function Image (W : Keywords) return String is (Spellings (W).Text (1 .. Spellings (W).Length));

   function Word_Of (Lower : String) return Words is
      H : Hash := Hash_Of (Lower);
   begin
      while Places (H) /= No_Word loop
         if Image (Places (H)) = Lower then
            return Places (H);
         end if;
         H := H + 1;
      end loop;
      return No_Word;
   end Word_Of;

   --  ASCII letters in lower case, and the Kelvin sign, whose lower case is an ordinary
   --  k
   function Keyword_Of (S : String) return Words is
      L : String (1 .. Max_Word);
      N : Natural := 0;
      I : Positive := S'First;
   begin
      if S'Length not in 2 .. Max_Word + 2 then
         return No_Word;
      end if;
      while I <= S'Last loop
         if N = Max_Word then
            return No_Word;
         end if;
         N := N + 1;
         case S (I) is
            when 'A' .. 'Z' =>
               L (N) := Character'Val (Character'Pos (S (I)) + 32);
            when 'a' .. 'z' =>
               L (N) := S (I);
            when Character'Val (16#E2#) =>
               if I + 2 <= S'Last
                    and then S (I + 1) = Character'Val (16#84#)
                    and then S (I + 2) = Character'Val (16#AA#)
               then
                  L (N) := 'k';
                  I := I + 2;
               else
                  return No_Word;
               end if;
            when others =>
               return No_Word;
         end case;
         I := I + 1;
      end loop;
      return Word_Of (L (1 .. N));
   end Keyword_Of;

   --------------
   --  Comments --
   --------------

   --  After the two dashes: nothing, no blank, at least three blanks, or a line of
   --  dashes at the end
   function Is_Verbatim (T : String) return Boolean is
      I : Integer := T'First + 2;
      N : Natural := 0;

      function Ends_Line (K : Positive) return Boolean is
        (T (K) in ASCII.LF | ASCII.CR
           or else (K + 2 <= T'Last
                      and then T (K) = Character'Val (16#E2#)
                      and then T (K + 1) = Character'Val (16#80#)
                      and then Character'Pos (T (K + 2)) in 16#A8# | 16#A9#));
   begin
      if I > T'Last or else T (I) /= ' ' then
         return True;
      end if;
      while N < 3 loop
         exit when Space_At (T, I) = 0;
         I := I + Space_At (T, I);
         N := N + 1;
      end loop;
      return
        N = 3
          or else (T'Length >= 6
                     and then T (T'Last - 3 .. T'Last) = "----"
                     and then (for all K in T'First + 2 .. T'Last - 4 => not Ends_Line (K)));
   end Is_Verbatim;

   --  The end of a line of code: a semicolon or one of these words, perhaps with a
   --  comment behind it
   function Is_Code (T : String) return Boolean is

      function Starts (I : Positive; Word : String) return Boolean is
        (I + Word'Length - 1 <= T'Last and then Ada.Characters.Handling.To_Lower (T (I .. I + Word'Length - 1)) = Word);

      function Head (I : Positive) return Natural is  --  length of what may end the code at I
        (if T (I) = ';'
         then 1
         elsif T (I) not in 'A' .. 'Z' | 'a' .. 'z' or else (I > T'First and then Is_Word (T (I - 1)))
         then 0
         elsif Starts (I, "is")
         then 2
         elsif Starts (I, "then") or else Starts (I, "loop") or else Starts (I, "else")
         then 4
         elsif Starts (I, "begin")
         then 5
         elsif Starts (I, "record")
         then 6
         elsif Starts (I, "declare")
         then 7
         else 0);

      function Is_End (From : Positive) return Boolean is
         I : Positive := From;
      begin
         while Space_At (T, I) > 0 loop
            I := I + Space_At (T, I);
         end loop;
         return
           I > T'Last
             or else (I < T'Last
                        and then T (I .. I + 1) = "--"
                        and then (for all K in I .. T'Last =>
                                    T (K) not in ASCII.LF | ASCII.CR
                                      and then not
                                        (K + 2 <= T'Last
                                           and then T (K) = Character'Val (16#E2#)
                                           and then T (K + 1) = Character'Val (16#80#)
                                           and then Character'Pos (T (K + 2)) in 16#A8# | 16#A9#)));
      end Is_End;
   begin
      return (for some I in T'Range => Head (I) > 0 and then Is_End (I + Head (I)));
   end Is_Code;

   --  Commented-out code ("-- " and a statement) keeps its lines; prose ("-- ") is
   --  refilled.
   procedure Mark_Code (S : in out Source; L : Slice) is
      Data : Comment_Lists.Elements renames S.Comments.Data.all;

      function Image (I : Natural) return String is (S.Text (Data (I).From + 1 .. Data (I).To));

      function Starts_Code (I : Natural) return Boolean is
         T : constant String := Image (I);
      begin
         return T'Length > 3 and then T (T'First + 2) = ' ' and then Space_At (T, T'First + 3) = 0;
      end Starts_Code;

      I : Natural := L.First;
      J : Natural;
   begin
      while I < L.Last loop
         J := I;
         while J < L.Last
                 and then (Starts_Code (J) or else (J > I and then Data (J).Verbatim))
                 and then (J = I or else not Data (J).Blank)
         loop
            J := J + 1;
         end loop;
         if J = I then
            I := I + 1;
         else
            if (for some K in I .. J - 1 => Is_Code (Image (K))) then
               for K in I .. J - 1 loop
                  Data (K).Verbatim := True;
               end loop;
            end if;
            I := J;
         end if;
      end loop;
   end Mark_Code;

   ----------
   --  Read --
   ----------

   procedure Report (S : in out Source; From, To : Natural; Message : String; After, By_Parser : Boolean := False) is
   begin
      Problem_Lists.Append
        (S.Problems, (From, To, After, By_Parser, Ada.Strings.Unbounded.To_Unbounded_String (Message)));
   end Report;

   procedure Match_Parentheses (S : in out Source) is
      T : Token_Lists.Elements renames S.List.Data.all;

      procedure Pair (Open, Close : Words) is
         Top   : Integer := -1;  --  a stack within Match: each opening one names the one around it
         Depth : Natural := 0;
         Up    : Integer;
      begin
         for K in 0 .. S.List.Count - 1 loop
            if T (K).Word = Open then
               T (K).Match := Top + 1;
               Top := K;
               Depth := Depth + 1;
               if Depth > Max_Depth and then S.Too_Deep < 0 then
                  S.Too_Deep := K;
               end if;
            elsif T (K).Word = Close and then Top >= 0 then
               Up := T (Top).Match - 1;
               T (Top).Match := K;
               Top := Up;
               Depth := Depth - 1;
            end if;
         end loop;
         while Top >= 0 loop
            Up := T (Top).Match - 1;
            T (Top).Match := S.List.Count - 1;
            Top := Up;
         end loop;
      end Pair;

      --  Each kind is paired for itself, so ( [ ) ] needs a look of its own.
      procedure Find_Unpaired is
         Opened : array (1 .. Max_Depth) of Natural;
         Top    : Natural := 0;
      begin
         S.Unpaired := -1;
         for K in 0 .. S.List.Count - 1 loop
            if T (K).Word in Open_Paren | Open_Bracket then
               exit when Top = Max_Depth;
               Top := Top + 1;
               Opened (Top) := K;
            elsif T (K).Word in Close_Paren | Close_Bracket then
               if Top = 0
                    or else T (Opened (Top)).Word /= (if T (K).Word = Close_Paren then Open_Paren else Open_Bracket)
               then
                  S.Unpaired := K;
                  return;
               end if;
               Top := Top - 1;
            end if;
         end loop;
         if Top > 0 then
            S.Unpaired := Opened (Top);
         end if;
      end Find_Unpaired;
   begin
      S.Too_Deep := -1;
      Pair (Open_Paren, Close_Paren);
      Pair (Open_Bracket, Close_Bracket);
      Find_Unpaired;
   end Match_Parentheses;

   procedure Read (S : in out Source; Text : String) is
      N : constant Natural := Text'Length;

      I : Natural := 0;  --  bytes read
      U : Natural := 0;  --  the same in UTF-16 units

      Lines         : Natural := 0;  --  line breaks since the last token or comment
      Line_Start    : Natural := 0;  --  in units, as columns are
      Code_Column   : Natural := 0;  --  first column of the latest line with code
      Line_Has_Code : Boolean := False;
      Lead          : Slice;  --  comments that wait for their token

      function At_Offset (K : Natural) return Character is (if K < N then Text (Text'First + K) else ASCII.NUL)
        with Inline;

      procedure Push (Kind : Kinds; Word : Words; To, Length : Natural) is
         Column : constant Natural := U - Line_Start;
      begin
         if not Line_Has_Code then
            Code_Column := Column;
            Line_Has_Code := True;
         end if;
         Token_Lists.Append
           (S.List,
            (Kind      => Kind,
             Word      => Word,
             From      => I,
             To        => To,
             At_Unit   => U,
             Length    => Length,
             Column    => Column,
             Blank     => Lines > 1 or else (not Is_Empty (Lead) and then S.Comments.Data (Lead.First).Blank),
             Gap_Blank => Lines > 1,
             Lead      => Lead,
             Trail     => (S.Comments.Count, S.Comments.Count),
             Match     => 0));
         Lead := (S.Comments.Count, S.Comments.Count);
         Lines := 0;
         I := To;
         U := U + Length;
      end Push;

      procedure Read_Comment is
         E, To  : Natural := I;
         Column : constant Natural := U - Line_Start;
         Next   : Natural;
      begin
         while E < N and then Text (Text'First + E) /= ASCII.LF loop
            E := E + 1;
         end loop;
         Next := Units (Text (Text'First + I .. Text'First + E - 1));
         To := E;
         while To > I and then Space_Before (Text, Text'First + To) > 0 loop
            To := To - Space_Before (Text, Text'First + To);
         end loop;
         declare
            T        : String renames Text (Text'First + I .. Text'First + To - 1);
            Attached : constant Boolean :=
              S.List.Count > 0
                and then Is_Empty (Lead)
                and then (Line_Has_Code or else (Lines = 1 and then Column >= Code_Column + 8));
         begin
            Comment_Lists.Append
              (S.Comments,
               (From     => I,
                To       => To,
                At_Unit  => U,
                Length   => Units (T),
                Column   => Column,
                Verbatim => Is_Verbatim (T),
                Blank    => Lines > 1,
                Own      => not Line_Has_Code));
            if Attached then
               S.List.Data (S.List.Count - 1).Trail.Last := S.Comments.Count;
               Lead := (S.Comments.Count, S.Comments.Count);
            else
               Lead.Last := S.Comments.Count;
            end if;
         end;
         Lines := 0;
         I := E;
         U := U + Next;
      end Read_Comment;

      procedure Read_Word is
         E : Natural := I;
         L : Natural := 0;
      begin
         while E < N loop
            declare
               C : constant Character := Text (Text'First + E);
            begin
               exit when not (Is_Word (C) or else Is_Wide (C));
               L := L + Units (C);
               E := E + 1;
               if Is_Wide (C) then
                  while E < N and then Text (Text'First + E) in Continuation loop
                     E := E + 1;
                  end loop;
               end if;
            end;
         end loop;
         declare
            W : constant Words := Keyword_Of (Text (Text'First + I .. Text'First + E - 1));
         begin
            --  Access'Access, Integer'Range, ... : an attribute name is never a
            --  keyword.
            Push
              ((if W /= No_Word and then Word_At (S, S.List.Count - 1) /= Tick then Keyword else Identifier), W, E, L);
         end;
      end Read_Word;

      procedure Read_Number is
         Limit : constant Natural := Natural'Min (N, I + 80);
         E, F  : Natural := I;

         function Is_In (K : Natural; Hex, Low_Line, Point : Boolean) return Boolean is
           (K < Limit
              and then (Text (Text'First + K) in Digit
                          or else (Hex and then Text (Text'First + K) in 'a' .. 'f' | 'A' .. 'F')
                          or else (Low_Line and then Text (Text'First + K) = '_')
                          or else (Point and then Text (Text'First + K) = '.')));

         procedure Digits_From (K : in out Natural; Hex, Low_Line, Point : Boolean) is
         begin
            while Is_In (K, Hex, Low_Line, Point) loop
               K := K + 1;
            end loop;
         end Digits_From;

         procedure Exponent (K : in out Natural) is
            X : Natural := K + 1;
         begin
            if K < Limit and then At_Offset (K) in 'e' | 'E' then
               if X < Limit and then At_Offset (X) in '+' | '-' then
                  X := X + 1;
               end if;
               if Is_In (X, False, False, False) then
                  Digits_From (X, False, False, False);
                  K := X;
               end if;
            end if;
         end Exponent;
      begin
         Digits_From (E, False, True, False);
         F := E + 1;
         if E < Limit and then At_Offset (E) = '#' then
            Digits_From (F, True, True, True);
         end if;
         if F > E + 1 and then F < Limit and then At_Offset (F) = '#' then
            E := F + 1;
         elsif E < Limit and then At_Offset (E) = '.' and then Is_In (E + 1, False, False, False) then
            E := E + 1;
            Digits_From (E, False, True, False);
         end if;
         Exponent (E);
         Push (Number, No_Word, E, E - I);
      end Read_Number;

      procedure Read_String is
         E, L : Natural;
      begin
         E := I + 1;
         loop
            if E >= N or else At_Offset (E) = ASCII.LF then
               L := Units (Text (Text'First + I .. Text'First + E - 1));
               Report (S, U, U + L, "missing string quote");
               exit;
            elsif At_Offset (E) = '"' then
               if At_Offset (E + 1) = '"' then
                  E := E + 2;
               else
                  E := E + 1;
                  L := Units (Text (Text'First + I .. Text'First + E - 1));
                  exit;
               end if;
            else
               E := E + 1;
            end if;
         end loop;
         Push (Tokens.Text, No_Word, E, L);
      end Read_String;

      procedure Read_Tick is
         Last : constant Integer := S.List.Count - 1;
         Size : Natural := 0;  --  bytes of the character between two quotes; only one UTF-16 unit counts
      begin
         if I + 1 < N then
            Size := 1;
            while I + 1 + Size < N and then At_Offset (I + 1 + Size) in Continuation loop
               Size := Size + 1;
            end loop;
         end if;
         if not
              (Kind_At (S, Last) in Identifier | Tokens.Text | Char
                 or else Word_At (S, Last) in Close_Paren | Close_Bracket | K_All)
              and then Size in 1 .. 3
              and then At_Offset (I + 1 + Size) = '''
         then
            Push (Char, No_Word, I + 2 + Size, 3);
         else
            Push (Operator, Tick, I + 1, 1);
         end if;
      end Read_Tick;

      procedure Read_Operator is
         C    : constant Character := At_Offset (I);
         D    : constant Character := At_Offset (I + 1);
         Two  : constant Words :=
           (case C is
              when '=' => (if D = '>' then Arrow else No_Word),
              when '.' => (if D = '.' then Dots else No_Word),
              when '*' => (if D = '*' then Power else No_Word),
              when ':' => (if D = '=' then Assign else No_Word),
              when '/' => (if D = '=' then Not_Equal else No_Word),
              when '>' => (if D = '=' then At_Least elsif D = '>' then Close_Label else No_Word),
              when '<' => (if D = '=' then At_Most elsif D = '<' then Open_Label elsif D = '>' then Box else No_Word),
              when others => No_Word);
         One  : constant Words :=
           (case C is
              when '-' => Minus,
              when '+' => Plus,
              when '*' => Star,
              when '/' => Slash,
              when '&' => Ampersand,
              when '=' => Equal,
              when '<' => Less,
              when '>' => Greater,
              when '|' => Bar,
              when ':' => Colon,
              when ';' => Semicolon,
              when ',' => Comma,
              when '.' => Dot,
              when '(' => Open_Paren,
              when ')' => Close_Paren,
              when '[' => Open_Bracket,
              when ']' => Close_Bracket,
              when '@' => Target_Name,
              when others => No_Word);
         Size : Positive := 1;
      begin
         if Two /= No_Word then
            Push (Operator, Two, I + 2, 2);
         elsif One /= No_Word then
            Push (Operator, One, I + 1, 1);
         else
            while At_Offset (I + Size) in Continuation loop
               Size := Size + 1;
            end loop;
            Report (S, U, U + 1, "illegal character """ & Text (Text'First + I .. Text'First + I + Size - 1) & """");
            I := I + Size;
            U := U + 1;
         end if;
      end Read_Operator;

   begin
      Free (S.Text);
      Token_Lists.Clear (S.List);
      Comment_Lists.Clear (S.Comments);
      Problem_Lists.Clear (S.Problems);
      S.Tail := (0, 0);
      S.Text := new String (1 .. N);
      S.Text.all := Text;
      while I < N loop
         case Text (Text'First + I) is
            when ASCII.LF =>
               Lines := Lines + 1;
               I := I + 1;
               U := U + 1;
               Line_Start := U;
               Line_Has_Code := False;
            when ' ' | ASCII.HT | ASCII.CR | ASCII.FF =>
               I := I + 1;
               U := U + 1;
            when 'A' .. 'Z' | 'a' .. 'z' | Character'Val (16#C3#) .. Character'Val (16#FF#) =>
               Read_Word;
            when Digit =>
               Read_Number;
            when '"' =>
               Read_String;
            when ''' =>
               Read_Tick;
            when '-' =>
               if At_Offset (I + 1) = '-' then
                  Read_Comment;
               else
                  Read_Operator;
               end if;
            when others =>
               Read_Operator;
         end case;
      end loop;
      S.Units := U;
      S.Tail := Lead;
      for K in 0 .. S.List.Count - 1 loop
         Mark_Code (S, S.List.Data (K).Lead);
      end loop;
      Mark_Code (S, S.Tail);
      Match_Parentheses (S);
   end Read;

   procedure Free (S : in out Source) is
   begin
      Free (S.Text);
      Token_Lists.Free (S.List);
      Comment_Lists.Free (S.Comments);
      Problem_Lists.Free (S.Problems);
   end Free;

   function Joined (S : Source; A, B : Integer) return String is
      R : String (1 .. (if A < B then S.List.Data (B - 1).To - S.List.Data (A).From else 0));
      N : Natural := 0;
   begin
      for K in A .. B - 1 loop
         declare
            T : constant String := Image (S, K);
         begin
            R (N + 1 .. N + T'Length) := T;
            N := N + T'Length;
         end;
      end loop;
      return R (1 .. N);
   end Joined;

begin
   for W in Keywords loop
      declare
         T : constant String := Ada.Characters.Handling.To_Lower (W'Image);
         H : Hash;
      begin
         Spellings (W).Length := T'Length - 2;
         Spellings (W).Text (1 .. T'Length - 2) := T (T'First + 2 .. T'Last);
         H := Hash_Of (Image (W));
         while Places (H) /= No_Word loop
            H := H + 1;
         end loop;
         Places (H) := W;
      end;
   end loop;
end Tokens;
