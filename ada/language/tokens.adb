--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling;
with Ada.Unchecked_Deallocation;
with Unicode_Text;
use Unicode_Text;

package body Tokens with SPARK_Mode is

   pragma Unevaluated_Use_Of_Old (Allow);

   pragma Suppress (All_Checks);  --  proved to be free of errors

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

   --  With blanks behind the word
   subtype Spelling is String (1 .. 12);
   Spellings : constant array (Keywords) of Spelling :=
     [K_Abort => "abort       ", K_Abs => "abs         ", K_Abstract => "abstract    ", K_Accept => "accept      ",
      K_Access => "access      ", K_Aliased => "aliased     ", K_All => "all         ", K_And => "and         ",
      K_Array => "array       ", K_At => "at          ", K_Begin => "begin       ", K_Body => "body        ",
      K_Case => "case        ", K_Constant => "constant    ", K_Declare => "declare     ", K_Delay => "delay       ",
      K_Delta => "delta       ", K_Digits => "digits      ", K_Do => "do          ", K_Else => "else        ",
      K_Elsif => "elsif       ", K_End => "end         ", K_Entry => "entry       ", K_Exception => "exception   ",
      K_Exit => "exit        ", K_For => "for         ", K_Function => "function    ", K_Generic => "generic     ",
      K_Goto => "goto        ", K_If => "if          ", K_In => "in          ", K_Interface => "interface   ",
      K_Is => "is          ", K_Limited => "limited     ", K_Loop => "loop        ", K_Mod => "mod         ",
      K_New => "new         ", K_Not => "not         ", K_Null => "null        ", K_Of => "of          ",
      K_Or => "or          ", K_Others => "others      ", K_Out => "out         ", K_Overriding => "overriding  ",
      K_Package => "package     ", K_Parallel => "parallel    ", K_Pragma => "pragma      ",
      K_Private => "private     ", K_Procedure => "procedure   ", K_Protected => "protected   ",
      K_Raise => "raise       ", K_Range => "range       ", K_Record => "record      ", K_Rem => "rem         ",
      K_Renames => "renames     ", K_Requeue => "requeue     ", K_Return => "return      ",
      K_Reverse => "reverse     ", K_Select => "select      ", K_Separate => "separate    ",
      K_Some => "some        ", K_Subtype => "subtype     ", K_Synchronized => "synchronized",
      K_Tagged => "tagged      ", K_Task => "task        ", K_Terminate => "terminate   ", K_Then => "then        ",
      K_Type => "type        ", K_Until => "until       ", K_Use => "use         ", K_When => "when        ",
      K_While => "while       ", K_With => "with        ", K_Xor => "xor         "];

   function Image (W : Keywords) return String is
      Last : Positive := Spelling'Last;
   begin
      while Last > 1 and then Spellings (W) (Last) = ' ' loop
         pragma Loop_Invariant (Last in Spelling'Range);
         pragma Loop_Variant (Decreases => Last);
         Last := Last - 1;
      end loop;
      return Spellings (W) (1 .. Last);
   end Image;

   --  Keywords are found by hashing (open addressing): from its hash on, a word is looked for until a free place.
   --  There are far more places than keywords, so there always is one. Places is filled while the package is
   --  elaborated.
   type Hash is mod 512;
   Places : array (Hash) of Words range No_Word .. K_Xor := [others => No_Word];  --  a keyword is at its hash or behind

   function Hash_Of (S : Spelling) return Hash is
      H : Hash := 0;
   begin
      for C of S loop
         exit when C = ' ';
         H := H * 7 + Character'Pos (C);
      end loop;
      return H;
   end Hash_Of;

   --  The keyword of this spelling, or No_Word
   function Word_Of (Lower : Spelling) return Words
   with Global => Places
   is
      H : Hash := Hash_Of (Lower);
   begin
      for Unused in Hash loop
         exit when Places (H) = No_Word;
         if Spellings (Places (H)) = Lower then
            return Places (H);
         end if;
         H := H + 1;
      end loop;
      return No_Word;
   end Word_Of;

   --  The keyword that S is, in any mix of cases, or No_Word. Letters are made lower case as JavaScript does it:
   --  besides ASCII letters, only the Kelvin sign (U+212A, three bytes) has an ASCII letter as its lower case, an
   --  ordinary k. No keyword has more than one k, hence the two extra bytes in the limit of the length.
   function Keyword_Of (S : String) return Words
   with Pre => S /= "" and then S'Last <= Max_Length
   is
      L : Spelling := [others => ' '];
      N : Natural := 0;
      I : Positive := S'First;
   begin
      if S'Length not in 2 .. Spelling'Last + 2 then
         return No_Word;
      end if;
      while I <= S'Last loop
         pragma Loop_Invariant (I >= S'First and then N <= Spelling'Last);
         pragma Loop_Variant (Increases => I);
         if N = Spelling'Last then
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
      return Word_Of (L);
   end Keyword_Of;

   --------------
   --  Comments --
   --------------

   --  Whether comment T, which begins with its two dashes and has no white space at its end, keeps its own line break
   --  and spacing. It does if nothing, no blank or at least three blanks follow the two dashes, or if it ends in
   --  four or more dashes. What is not verbatim has therefore at least one word, which Layout relies on.
   function Is_Verbatim (T : String) return Boolean
   with Pre => T /= "" and then T'Last <= Max_Length
   is
      I : Integer := T'First + 2;
      N : Natural := 0;

      function Ends_Line (K : Positive) return Boolean is
        (T (K) in ASCII.LF | ASCII.CR
           or else (K <= T'Last - 2
                      and then T (K) = Character'Val (16#E2#)
                      and then T (K + 1) = Character'Val (16#80#)
                      and then Character'Pos (T (K + 2)) in 16#A8# | 16#A9#))
      with Pre => K in T'Range;
   begin
      if I > T'Last or else T (I) /= ' ' then
         return True;
      end if;
      while N < 3 loop
         pragma Loop_Invariant (I in T'First + 2 .. T'Last + 1);
         pragma Loop_Variant (Increases => N);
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
   function Is_Code (T : String) return Boolean
   with Pre => T'Last <= Max_Length
   is

      function Starts (I : Positive; Word : String) return Boolean is
        (Word'Length - 1 <= T'Last - I
           and then Ada.Characters.Handling.To_Lower (T (I .. I + (Word'Length - 1))) = Word)
      with Pre => I in T'Range and then Word'Length <= 10;

      --  Length of what may end the code at I
      function Head (I : Positive) return Natural is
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
         else 0)
      with Pre => I in T'Range;

      function Is_End (From : Positive) return Boolean
      with Pre => T'Last <= Max_Length and then From in T'First .. T'Last + 1
      is
         I : Positive := From;
      begin
         while Space_At (T, I) > 0 loop
            pragma Loop_Invariant (I in T'Range);
            pragma Loop_Variant (Increases => I);
            I := I + Space_At (T, I);
         end loop;
         return
           I > T'Last
             or else (I < T'Last
                        and then T (I .. I + 1) = "--"
                        and then (for all K in I .. T'Last =>
                                    T (K) not in ASCII.LF | ASCII.CR
                                      and then not
                                        (K <= T'Last - 2
                                           and then T (K) = Character'Val (16#E2#)
                                           and then T (K + 1) = Character'Val (16#80#)
                                           and then Character'Pos (T (K + 2)) in 16#A8# | 16#A9#)));
      end Is_End;
   begin
      return (for some I in T'Range => Head (I) > 0 and then Is_End (I + Head (I)));
   end Is_Code;

   --  Commented-out code (two dashes, one blank and a statement) keeps its lines; prose is refilled.
   --  One line does not say which of the two it is, so whole runs of comments of L are judged: lines with exactly one
   --  blank behind the dashes, and verbatim lines between or behind them, up to an empty line. If any line of a run
   --  ends like code, all of it is verbatim.
   procedure Mark_Code (S : in out Source; L : Slice)
   with
     Always_Terminates,
     Pre  => Is_Read (S) and then Is_Slice (L, S.Comments.Count),
     Post =>
       Is_Read (S)
         and then S.List.Count = S.List.Count'Old
         and then S.Comments.Count = S.Comments.Count'Old
         and then S.Problems.Count = S.Problems.Count'Old
   is
      function Image (I : Natural) return String is
        (S.Text (S.Comments.Data (I).From + 1 .. S.Comments.Data (I).To))
      with Pre => Is_Read (S) and then I < S.Comments.Count;

      function Starts_Code (I : Natural) return Boolean
      with Pre => Is_Read (S) and then I < S.Comments.Count
      is
         T : constant String := Image (I);
      begin
         return T'Length > 3 and then T (T'First + 2) = ' ' and then Space_At (T, T'First + 3) = 0;
      end Starts_Code;

      I : Natural := L.First;
      J : Natural;
   begin
      while I < L.Last loop
         pragma Loop_Invariant (Is_Read (S));
         pragma Loop_Invariant (S.List.Count = S.List.Count'Loop_Entry);
         pragma Loop_Invariant (S.Comments.Count = S.Comments.Count'Loop_Entry);
         pragma Loop_Variant (Increases => I);
         J := I;
         while J < L.Last
                 and then (Starts_Code (J) or else (J > I and then S.Comments.Data (J).Verbatim))
                 and then (J = I or else not S.Comments.Data (J).Blank)
         loop
            pragma Loop_Invariant (J in I .. L.Last - 1);
            pragma Loop_Variant (Increases => J);
            J := J + 1;
         end loop;
         if J = I then
            I := I + 1;
         else
            if (for some K in I .. J - 1 => Is_Code (Image (K))) then
               for K in I .. J - 1 loop
                  S.Comments.Data (K).Verbatim := True;
                  pragma Loop_Invariant (Is_Read (S));
                  pragma Loop_Invariant (S.List.Count = S.List.Count'Loop_Entry);
                  pragma Loop_Invariant (S.Comments.Count = S.Comments.Count'Loop_Entry);
               end loop;
            end if;
            I := J;
         end if;
      end loop;
   end Mark_Code;

   ----------
   --  Read --
   ----------

   procedure Report
     (Problems : in out Problem_Lists.List; From, To : Natural; Message : String; After, By_Parser : Boolean := False)
   is
   begin
      Problem_Lists.Append
        (Problems, (From, To, After, By_Parser, Ada.Strings.Unbounded.To_Unbounded_String (Message)));
   end Report;

   --  Sets Match of all tokens, Too_Deep and Unpaired.
   --  The stack of open parentheses needs no memory of its own. As long as one is open, its Match holds the one around
   --  it, plus 1, or 0 if there is none: a number not greater than its own index. Closing it puts the closing one
   --  there, whose index is greater. So the last loop can tell which ones were never closed.
   procedure Match_Parentheses (S : in out Source)
   with
     Always_Terminates,
     Pre  => Is_Read (S),
     Post =>
       Is_Read (S) and then S.Problems.Count = S.Problems.Count'Old
   is

      --  Of open parentheses of one kind, within Match: each names the one around it
      type Stack is record
         Top      : Integer := -1;
         Depth    : Integer := 0;
         Too_Deep : Integer := -1;
      end record;
      Round, Square : Stack;

      procedure Set_Match (K, To : Natural)
      with
        Always_Terminates,
        Pre  => Is_Read (S) and then K < S.List.Count and then To < S.List.Count,
        Post =>
          Is_Read (S)
            and then S.List.Count = S.List.Count'Old
            and then S.Problems.Count = S.Problems.Count'Old
            and then (for all I in 0 .. S.List.Count - 1 =>
                        S.List.Data (I).Match = (if I = K then To else Token_Lists.Model (S.List)'Old (I).Match))
      is
      begin
         S.List.Data (K).Match := To;
      end Set_Match;

      procedure Open (Around : in out Stack; K : Natural) is
      begin
         Set_Match (K, Around.Top + 1);
         Around.Top := K;
         Around.Depth := Around.Depth + 1;
         if Around.Depth > Max_Depth and then Around.Too_Deep < 0 then
            Around.Too_Deep := K;
         end if;
      end Open;

      procedure Close (Around : in out Stack; K : Natural) is
         Up : Integer;
      begin
         if Around.Top >= 0 then
            Up := S.List.Data (Around.Top).Match - 1;
            Set_Match (Around.Top, K);
            Around.Top := Up;
            Around.Depth := Around.Depth - 1;
         end if;
      end Close;

      --  Each kind is paired for itself, so ( [ ) ] needs a look of its own, and so does the depth of both kinds
      --  together. The search ends where more than Max_Depth are open. That is a problem of its own, so Unpaired stays
      --  -1 then.
      procedure Find_Unpaired
      with Always_Terminates, Pre => Is_Read (S), Post => Is_Read (S) and then S.Problems.Count = S.Problems.Count'Old
      is
         Opened : array (1 .. Max_Depth) of Natural := [others => 0];
         Top    : Natural := 0;
      begin
         S.Unpaired := -1;
         for K in 0 .. S.List.Count - 1 loop
            pragma Loop_Invariant (Top <= Max_Depth and then (for all I in 1 .. Top => Opened (I) < K));
            if S.List.Data (K).Word in Open_Paren | Open_Bracket then
               if Top = Max_Depth then
                  if S.Too_Deep < 0 then
                     S.Too_Deep := K;
                  end if;
                  return;
               end if;
               Top := Top + 1;
               Opened (Top) := K;
            elsif S.List.Data (K).Word in Close_Paren | Close_Bracket then
               if Top = 0
                    or else S.List.Data (Opened (Top)).Word
                            /= (if S.List.Data (K).Word = Close_Paren then Open_Paren else Open_Bracket)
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
      for K in 0 .. S.List.Count - 1 loop
         pragma Loop_Invariant (Is_Read (S) and then S.List.Count = S.List.Count'Loop_Entry);
         pragma Loop_Invariant (S.Problems.Count = S.Problems.Count'Loop_Entry);
         pragma Loop_Invariant (for all I in 0 .. K - 1 => S.List.Data (I).Match <= K);
         pragma Loop_Invariant (Round.Top in -1 .. K - 1 and then Round.Depth in -K .. K and then Round.Too_Deep < K);
         pragma Loop_Invariant
           (Square.Top in -1 .. K - 1 and then Square.Depth in -K .. K and then Square.Too_Deep < K);
         Set_Match (K, 0);
         case S.List.Data (K).Word is
            when Open_Paren    => Open (Round, K);
            when Close_Paren   => Close (Round, K);
            when Open_Bracket  => Open (Square, K);
            when Close_Bracket => Close (Square, K);
            when others        => null;
         end case;
      end loop;
      S.Too_Deep := (if Round.Too_Deep >= 0 then Round.Too_Deep else Square.Too_Deep);

      --  One that was never closed names none behind it.
      for K in 0 .. S.List.Count - 1 loop
         pragma Loop_Invariant (Is_Read (S) and then S.List.Count = S.List.Count'Loop_Entry);
         pragma Loop_Invariant (S.Problems.Count = S.Problems.Count'Loop_Entry);
         if S.List.Data (K).Word in Open_Paren | Open_Bracket and then S.List.Data (K).Match <= K then
            Set_Match (K, S.List.Count - 1);
         end if;
      end loop;
      Find_Unpaired;
   end Match_Parentheses;

   --  One pass over the bytes. I and U are the place in bytes and in UTF-16 units; each of the local procedures reads
   --  one token or comment and moves both behind it.
   procedure Read (S : in out Source; Text : String) is
      N : constant Natural := Text'Length;

      I : Natural := 0;  --  bytes read
      U : Natural := 0;  --  the same in UTF-16 units

      Lines         : Natural := 0;  --  line breaks since the last token or comment
      Line_Start    : Natural := 0;  --  in units, as columns are
      Code_Column   : Natural := 0;  --  first column of the latest line with code
      Line_Has_Code : Boolean := False;
      Lead          : Slice;  --  comments that wait for their token

      --  Between two tokens. There are at most as many tokens, comments and problems as bytes, so that no list reaches
      --  its Max_Count; and at most two units for each byte, so that no position overflows.
      function Is_Between return Boolean is
        (Is_Read (S)
           and then S.Text'Last = N
           and then Text'First = 1
           and then Text'Last = N
           and then I <= N
           and then U <= 2 * I
           and then Lines <= I
           and then Line_Start <= U
           and then Code_Column <= U
           and then S.List.Count <= I
           and then S.Comments.Count <= I
           and then S.Problems.Count <= I
           and then (S.List.Count = 0 or else S.List.Data (S.List.Count - 1).To <= I)
           and then Is_Slice (Lead, S.Comments.Count)
           and then Lead.Last = S.Comments.Count)
      with Ghost;

      --  The byte at offset K; NUL behind the end, which none of the comparisons below looks for
      function At_Offset (K : Natural) return Character is (if K < N then Text (Text'First + K) else ASCII.NUL)
        with Inline;

      --  Adds the token from I to To, of Length units, with the comments that were waiting, and goes on behind it
      procedure Push (Kind : Kinds; Word : Words; To, Length : Natural)
      with
        Always_Terminates,
        Pre  => Is_Between and then To in I + 1 .. N and then Length <= 2 * (To - I),
        Post => Is_Between and then I = To and then S.Problems.Count = S.Problems.Count'Old
      is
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

      --  A comment up to the end of the line. What says where it belongs is at type Token.
      procedure Read_Comment
      with
        Always_Terminates,
        Pre  => Is_Between and then At_Offset (I) = '-' and then At_Offset (I + 1) = '-',
        Post => Is_Between and then I > I'Old
      is
         E      : Natural := I;
         To     : Natural;
         Column : constant Natural := U - Line_Start;
         Next   : Natural;
      begin
         while E < N and then Text (Text'First + E) /= ASCII.LF loop
            E := E + 1;
            pragma Loop_Invariant (E in I + 1 .. N and then (E > I + 1 or else At_Offset (E) = '-'));
            pragma Loop_Variant (Increases => E);
         end loop;
         Next := Units (Text (Text'First + I .. Text'First + E - 1));
         To := E;
         declare
            First : constant Positive := Text'First + I + 2;  --  behind the dashes
            Last  : constant Natural := Text'First + E - 1;
            Line  : String renames Text (First .. Last);
         begin
            while To > I + 2 and then Space_Before (Line, Text'First + To) > 0 loop
               pragma Loop_Invariant (To in I + 3 .. E);
               pragma Loop_Variant (Decreases => To);
               To := To - Space_Before (Line, Text'First + To);
            end loop;
         end;
         declare
            First    : constant Positive := Text'First + I;
            Last     : constant Natural := Text'First + To - 1;
            T        : String renames Text (First .. Last);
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

      --  An identifier or a keyword
      procedure Read_Word
      with
        Always_Terminates,
        Pre  => Is_Between and then I < N and then (Is_Word (At_Offset (I)) or else Is_Wide (At_Offset (I))),
        Post => Is_Between and then I > I'Old
      is
         E : Natural := I;
         L : Natural := 0;
      begin
         while E < N loop
            declare
               C : constant Character := Text (Text'First + E);
            begin
               pragma Loop_Invariant (E in I .. N - 1 and then L <= 2 * (E - I));
               pragma Loop_Variant (Increases => E);
               exit when not (Is_Word (C) or else Is_Wide (C));
               L := L + Units (C);
               E := E + 1;
               if Is_Wide (C) then
                  while E < N and then Text (Text'First + E) in Continuation loop
                     pragma Loop_Invariant (E in E'Loop_Entry .. N - 1);
                     pragma Loop_Variant (Increases => E);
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

      --  The longest beginning that looks like a numeric literal (RM 2.4). Underscores may stand anywhere behind the
      --  first digit, but in the exponent only one at a time between digits, and a based literal may have any
      --  hexadecimal digits and points. If the second # is missing, the number ends ahead of the first; if no digit
      --  follows a point or an E, ahead of that. So 1..2 needs no blanks.
      procedure Read_Number
      with
        Always_Terminates,
        Pre  => Is_Between and then I < N and then At_Offset (I) in Digit,
        Post => Is_Between and then I > I'Old
      is
         E : Natural := I;
         F : Natural;

         function Is_In (K : Natural; Hex, Low_Line, Point : Boolean) return Boolean is
           (K < N
              and then (At_Offset (K) in Digit
                          or else (Hex and then At_Offset (K) in 'a' .. 'f' | 'A' .. 'F')
                          or else (Low_Line and then At_Offset (K) = '_')
                          or else (Point and then At_Offset (K) = '.')));

         procedure Digits_From (K : in out Natural; Hex, Low_Line, Point : Boolean)
         with
           Always_Terminates,
           Post =>
             K in K'Old .. Integer'Max (K'Old, N) and then (if Is_In (K'Old, Hex, Low_Line, Point) then K > K'Old)
         is
         begin
            while Is_In (K, Hex, Low_Line, Point) loop
               pragma Loop_Invariant (K in K'Loop_Entry .. N - 1);
               pragma Loop_Variant (Increases => K);
               K := K + 1;
            end loop;
         end Digits_From;

         procedure Exponent (K : in out Natural)
         with Always_Terminates, Pre => K <= N, Post => K in K'Old .. N
         is
            X : Natural;
         begin
            if K < N and then At_Offset (K) in 'e' | 'E' then
               X := K + 1;
               if X < N and then At_Offset (X) in '+' | '-' then
                  X := X + 1;
               end if;
               if Is_In (X, False, False, False) then
                  loop
                     Digits_From (X, False, False, False);
                     pragma Loop_Invariant (X in X'Loop_Entry + 1 .. N);
                     pragma Loop_Variant (Increases => X);
                     exit when At_Offset (X) /= '_' or else not Is_In (X + 1, False, False, False);
                     X := X + 1;
                  end loop;
                  K := X;
               end if;
            end if;
         end Exponent;
      begin
         Digits_From (E, False, True, False);
         F := E + 1;
         if E < N and then At_Offset (E) = '#' then
            Digits_From (F, True, True, True);
         end if;
         if F > E + 1 and then F < N and then At_Offset (F) = '#' then
            E := F + 1;
         elsif E < N and then At_Offset (E) = '.' and then Is_In (E + 1, False, False, False) then
            E := E + 1;
            Digits_From (E, False, True, False);
         end if;
         Exponent (E);
         Push (Number, No_Word, E, E - I);
      end Read_Number;

      --  A string literal up to its quote, or to the end of the line. A doubled quote is part of it.
      procedure Read_String
      with Always_Terminates, Pre => Is_Between and then I < N, Post => Is_Between and then I > I'Old
      is
         Start     : constant Natural := U;
         E         : Natural := I + 1;
         Is_Closed : Boolean := False;
      begin
         while not Is_Closed and then E < N and then At_Offset (E) /= ASCII.LF loop
            pragma Loop_Invariant (E > I);
            pragma Loop_Variant (Increases => E);
            if At_Offset (E) = '"' and then At_Offset (E + 1) = '"' then
               E := E + 2;
            else
               Is_Closed := At_Offset (E) = '"';
               E := E + 1;
            end if;
         end loop;
         Push (Tokens.Text, No_Word, E, Units (Text (Text'First + I .. Text'First + E - 1)));
         if not Is_Closed then
            Report (S.Problems, Start, U, "missing string quote");
         end if;
      end Read_String;

      --  An apostrophe begins a character literal if there is another one behind the next character, but not after a
      --  name, a closing parenthesis or bracket, `all`, a string or a character: there it is that of an attribute or a
      --  qualified expression, as in T'('A'). If that next character is a line feed, the apostrophe is a token of its
      --  own with a problem, so that no token goes over the end of a line.
      procedure Read_Tick
      with Always_Terminates, Pre => Is_Between and then I < N, Post => Is_Between and then I > I'Old
      is
         Last  : constant Integer := S.List.Count - 1;
         Start : constant Natural := U;
         Size  : Natural := 0;  --  bytes of the character between two quotes; only one UTF-16 unit counts
      begin
         if I + 1 < N then
            Size := 1;
            while I + 1 + Size < N and then At_Offset (I + 1 + Size) in Continuation loop
               pragma Loop_Invariant (I + 1 + Size < N);
               pragma Loop_Variant (Increases => Size);
               Size := Size + 1;
            end loop;
         end if;
         if not
              (Kind_At (S, Last) in Identifier | Tokens.Text | Char
                 or else Word_At (S, Last) in Close_Paren | Close_Bracket | K_All)
              and then Size in 1 .. 3
              and then At_Offset (I + 1 + Size) = '''
         then
            if At_Offset (I + 1) = ASCII.LF then
               Push (Operator, Tick, I + 1, 1);
               Report (S.Problems, Start, U, "line break in character literal");
            else
               Push (Char, No_Word, I + 2 + Size, 3);
            end if;
         else
            Push (Operator, Tick, I + 1, 1);
         end if;
      end Read_Tick;

      --  A delimiter, the longest that fits (RM 2.2), or an illegal character
      procedure Read_Operator
      with Always_Terminates, Pre => Is_Between and then I < N, Post => Is_Between and then I > I'Old
      is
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
               pragma Loop_Invariant (I + Size < N);
               pragma Loop_Variant (Increases => Size);
               Size := Size + 1;
            end loop;

            --  Any number of continuation bytes may stand here; a character has four bytes at most.
            Report
              (S.Problems,
               U,
               U + 1,
               "illegal character """ & Text (Text'First + I .. Text'First + I + Natural'Min (Size, 4) - 1) & """");
            I := I + Size;
            U := U + 1;
         end if;
      end Read_Operator;

      Before : Text_Access := S.Text;  --  freed last, because Text may be a part of it
   begin
      Token_Lists.Clear (S.List);
      Comment_Lists.Clear (S.Comments);
      Problem_Lists.Clear (S.Problems);
      S.Tail := (0, 0);
      S.Text := new String'(Text);
      S.Too_Deep := -1;
      S.Unpaired := -1;
      while I < N loop
         pragma Loop_Invariant (Is_Between);
         pragma Loop_Variant (Increases => I);
         case Text (Text'First + I) is
            when ASCII.LF =>
               Lines := Lines + 1;
               I := I + 1;
               U := U + 1;
               Line_Start := U;
               Line_Has_Code := False;
            when ' ' | ASCII.HT | ASCII.VT | ASCII.FF | ASCII.CR =>
               I := I + 1;
               U := U + 1;
            when Character'Val (16#C2#) =>
               --  U+0085 and U+00A0 are separators too. Only a line feed counts as a line, as in the editor.
               if At_Offset (I + 1) in Character'Val (16#85#) | Character'Val (16#A0#) then
                  I := I + 2;
                  U := U + 1;
               else
                  Read_Operator;
               end if;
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

      --  Runs of comments are complete only now.
      for K in 0 .. S.List.Count - 1 loop
         pragma Loop_Invariant (Is_Read (S) and then S.List.Count = S.List.Count'Loop_Entry);
         pragma Loop_Invariant (S.Comments.Count = S.Comments.Count'Loop_Entry);
         pragma Loop_Invariant (S.Problems.Count = S.Problems.Count'Loop_Entry);
         declare
            Before : constant Slice := S.List.Data (K).Lead;
         begin
            Mark_Code (S, Before);
         end;
      end loop;
      Mark_Code (S, Lead);
      Match_Parentheses (S);
      Free (Before);
   end Read;

   procedure Free (S : in out Source) is
   begin
      Free (S.Text);
      Token_Lists.Free (S.List);
      Comment_Lists.Free (S.Comments);
      Problem_Lists.Free (S.Problems);
   end Free;

   --  Data (1 .. Count) is used. A function returns it as a whole, which makes it on the heap; a variable of this size
   --  would not fit on the stack for a long name.
   type Bytes (Size : Natural) is record
      Count : Natural := 0;
      Data  : String (1 .. Size) := [others => ' '];
   end record;

   function Together (S : Source; A, B : Natural) return Bytes
   with
     Pre  => A < B and then Is_Row (S, A, B),
     Post =>
       Together'Result.Count <= Together'Result.Size
       and then Together'Result.Size = S.List.Data (B - 1).To - S.List.Data (A).From
   is
      First : constant Natural := S.List.Data (A).From;
   begin
      return R : Bytes (S.List.Data (B - 1).To - First) do
         for K in A .. B - 1 loop
            pragma Loop_Invariant (R.Count <= S.List.Data (K).From - First);
            declare
               T : constant String := Image (S, K);
            begin
               R.Data (R.Count + 1 .. R.Count + T'Length) := T;
               R.Count := R.Count + T'Length;
            end;
         end loop;
      end return;
   end Together;

   function Joined (S : Source; A, B : Integer) return String is
   begin
      if A >= B then
         return "";
      end if;
      declare
         R : constant Bytes := Together (S, A, B);
      begin
         return R.Data (1 .. R.Count);
      end;
   end Joined;

begin
   for W in Keywords loop
      declare
         H : Hash := Hash_Of (Spellings (W));
      begin
         for Unused in Hash loop
            if Places (H) = No_Word then
               Places (H) := W;
               exit;
            end if;
            H := H + 1;
         end loop;
      end;
   end loop;
end Tokens;
