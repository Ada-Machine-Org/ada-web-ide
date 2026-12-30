--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Latin_1; use Ada.Characters.Latin_1;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Long_Texts;
with Texts;                  use Texts;

--  One pass over the text, by recursive descent, straight into JSON values. The grammar alone does not say whether a
--  name may be used again; for that, Headers, Closed and Tables hold the paths of names that were seen.
package body TOML is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use type JSON.Kinds;
   use type JSON.Value;

   function Parse (Text : String) return JSON.Value is

      At_Pos : Integer := Text'First;
      Line   : Positive := 1;
      Root   : constant JSON.Value := JSON.New_Object;

      --  What may not be opened again: tables with a header, values, and arrays that are not made of [[tables]]
      --    Headers  tables that a [header] or a dotted name made; a [header] for them is an error
      --    Closed   names with a value, also { } and [ ]; nothing may be added to them later
      --    Tables   arrays made of [[tables]], which only another [[header]] extends
      --  Each is written as a path, see Path.
      Headers, Closed, Tables : Texts.Sets.Set;

      --  Of arrays, inline tables and the parts of a dotted name: values as deep as that are read and freed recursively.
      Max_Depth : constant := 100;

      procedure Fail (Message : String) with No_Return;
      procedure Fail (Message : String) is
      begin
         raise Error with "line" & Line'Image & ": " & Message;
      end Fail;

      --  NUL after the end, so that callers need not ask for the end first; NUL in the text looks the same
      function Peek (Ahead : Natural := 0) return Character is
        (if At_Pos + Ahead <= Text'Last then Text (At_Pos + Ahead) else NUL);

      function Ended return Boolean is (At_Pos > Text'Last);
      function Next_Is (S : String) return Boolean is (Starts (Text (At_Pos .. Text'Last), S));

      --  All steps forward go through here, because it counts the lines.
      procedure Skip (Count : Positive := 1) is
      begin
         for I in 1 .. Count loop
            if Peek = LF then
               Line := Line + 1;
            end if;
            At_Pos := At_Pos + 1;
         end loop;
      end Skip;

      procedure Blanks is
      begin
         while Peek in ' ' | HT loop
            Skip;
         end loop;
      end Blanks;

      procedure Comment is
      begin
         if Peek = '#' then
            while not Ended and then Peek /= LF loop
               Skip;
            end loop;
         end if;
      end Comment;

      --  After a header or an assignment only blanks and a comment may follow.
      procedure End_Of_Line is
      begin
         Blanks;
         Comment;
         if Peek = CR and then Peek (1) = LF then
            Skip;
         end if;
         if Ended then
            return;
         elsif Peek /= LF then
            Fail ("the line should end before """ & Peek & """");
         end if;
         Skip;
      end End_Of_Line;

      procedure Lines is                        --  blanks, comments and line ends
      begin
         loop
            Blanks;
            Comment;
            exit when Peek not in LF | CR or else Ended;
            Skip;
         end loop;
      end Lines;

      function UTF_8 (Code : Natural) return String is
        (if Code < 16#80# then [1 => Character'Val (Code)]
         elsif Code < 16#800# then [Character'Val (16#C0# + Code / 64), Character'Val (16#80# + Code mod 64)]
         elsif Code < 16#10000# then
           [Character'Val (16#E0# + Code / 4096), Character'Val (16#80# + Code / 64 mod 64),
             Character'Val (16#80# + Code mod 64)]
         else [Character'Val (16#F0# + Code / 262144), Character'Val (16#80# + Code / 4096 mod 64),
               Character'Val (16#80# + Code / 64 mod 64), Character'Val (16#80# + Code mod 64)]);

      function Escape return String is          --  after the backslash
         C : constant Character := Peek;
         function Code (Digit_Count : Positive) return String is
            N : Natural := 0;
         begin
            Skip;
            if At_Pos + Digit_Count - 1 > Text'Last
              or else not (for all D of Text (At_Pos .. At_Pos + Digit_Count - 1) =>
                D in '0' .. '9' | 'a' .. 'f' | 'A' .. 'F')
            then
               Fail ("a character code needs" & Digit_Count'Image & " hexadecimal digits");
            end if;
            if Digit_Count = 8 and then Text (At_Pos .. At_Pos + 1) /= "00" then
               Fail ("no such character");
            end if;
            N := Natural'Value ("16#" & Text (At_Pos .. At_Pos + Digit_Count - 1) & "#");
            if N in 16#D800# .. 16#DFFF# or else N > 16#10FFFF# then
               Fail ("no such character");
            end if;
            Skip (Digit_Count);
            return UTF_8 (N);
         end Code;
      begin
         case C is
            when 'u' => return Code (4);
            when 'U' => return Code (8);
            when 'b' | 't' | 'n' | 'f' | 'r' | '"' | '\' =>
               Skip;
               return [1 => (case C is when 'b' => BS, when 't' => HT, when 'n' => LF, when 'f' => FF, when 'r' => CR,
                 when others => C)];
            when others => Fail ("unknown escape \" & C);
         end case;
      end Escape;

      --  A string in " or '. Multi: three quotes open one over several lines, which is not allowed for names.
      function Quoted (Multi : Boolean) return String is
         Q       : constant Character := Peek;
         Literal : constant Boolean := Q = ''';
         R       : Unbounded_String;
      begin
         if Multi and then Peek (1) = Q and then Peek (2) = Q then
            Skip (3);
            if Peek = CR and then Peek (1) = LF then
               Skip;
            end if;
            if Peek = LF then
               Skip;
            end if;
            loop
               if Ended then
                  Fail ("a string does not end");
               elsif Peek = Q and then Peek (1) = Q and then Peek (2) = Q then
                  --  Up to two quotes may stand right before the closing ones
                  while Peek (3) = Q loop
                     Append (R, Q);
                     Skip;
                  end loop;
                  Skip (3);
                  return To_String (R);
               elsif Peek = '\' and then not Literal then
                  Skip;
                  if Peek in ' ' | HT | CR | LF then
                     while Peek in ' ' | HT | CR | LF and then not Ended loop
                        Skip;
                     end loop;
                  else
                     Append (R, Escape);
                  end if;
               else
                  if Peek /= CR or else Peek (1) /= LF then          --  line ends of Windows become plain ones
                     Append (R, Peek);
                  end if;
                  Skip;
               end if;
            end loop;
         end if;
         Skip;
         loop
            if Ended or else Peek = LF then
               Fail ("a string does not end on its line");
            elsif Peek = Q then
               Skip;
               return To_String (R);
            elsif Peek = '\' and then not Literal then
               Skip;
               Append (R, Escape);
            else
               Append (R, Peek);
               Skip;
            end if;
         end loop;
      end Quoted;

      function Key return Lists.Vector is       --  a.b."c d"
         R : Lists.Vector;
      begin
         loop
            Blanks;
            if Peek in '"' | ''' then
               R.Append (Quoted (Multi => False));
            else
               declare
                  From : constant Integer := At_Pos;
               begin
                  while Peek in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' loop
                     Skip;
                  end loop;
                  if At_Pos = From then
                     Fail ((if Ended then "a name is missing" else "a name cannot start with """ & Peek & """"));
                  end if;
                  R.Append (Text (From .. At_Pos - 1));
               end;
            end if;
            Blanks;
            exit when Peek /= '.';
            if R.Last_Index = Max_Depth then
               Fail ("nested too deeply");
            end if;
            Skip;
         end loop;
         return R;
      end Key;

      --  NUL ends each name, so "a.b" as one name and a.b as two are different paths.
      function Path (Base, Name : String) return String is (Base & Name & NUL);

      function Any_Value (Depth : Natural) return JSON.Value;

      --  Name = value, into Table. Base is the path of Table. A dotted name opens tables on its way; the path is closed
      --  before the value is read.
      procedure Assignment (Table : JSON.Value; Base : String; Depth : Natural) is
         K      : constant Lists.Vector := Key;
         T      : JSON.Value := Table;
         Prefix : Unbounded_String := To_Unbounded_String (Base);
      begin
         if Peek /= '=' then
            Fail ("""="" is missing after " & Join (K, "."));
         end if;
         Skip;
         Blanks;
         for I in 1 .. K.Last_Index - 1 loop
            Prefix := To_Unbounded_String (Path (To_String (Prefix), K (I)));
            if not T.Has (K (I)) then
               T.Set (K (I), JSON.New_Object);
            elsif T.Get (K (I)).Kind /= JSON.Object_Kind or else Closed.Contains (To_String (Prefix)) then
               Fail (K (I) & " already has a value");
            end if;
            T := T.Get (K (I));
            Headers.Include (To_String (Prefix));
         end loop;
         if T.Has (K.Last_Element) then
            Fail (K.Last_Element & " already has a value");
         end if;
         Closed.Include (Path (To_String (Prefix), K.Last_Element));
         T.Set (K.Last_Element, Any_Value (Depth + K.Last_Index - 1));
      end Assignment;

      --  Takes everything that may belong to a number, a date or a word, and decides afterwards what it is.
      function Number_Or_Date return JSON.Value is
         From : constant Integer := At_Pos;
         function Clean (S : String) return String is
         begin
            for I in S'Range loop
               if S (I) = '_' and then (I = S'First or else I = S'Last
                 or else S (I - 1) not in '0' .. '9' | 'a' .. 'f' | 'A' .. 'F'
                                        or else S (I + 1) not in '0' .. '9' | 'a' .. 'f' | 'A' .. 'F')
               then
                  Fail ("""_"" belongs between digits");
               end if;
            end loop;
            return Replace (S, "_", "");
         end Clean;
      begin
         while Peek in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '_' | '+' | '-' | '.' | ':' loop
            Skip;
         end loop;
         if Peek = ' ' and then Peek (1) in '0' .. '9' and then Peek (3) = ':' then       --  a date and its time
            Skip;
            while Peek in '0' .. '9' | '+' | '-' | '.' | ':' | 'Z' | 'z' loop
               Skip;
            end loop;
         end if;
         declare
            Whole : String renames Text (From .. At_Pos - 1);
            Sign  : constant Boolean := Whole'Length > 0 and then Whole (Whole'First) in '+' | '-';
            S     : String renames Whole ((if Sign then Whole'First + 1 else Whole'First) .. Whole'Last);
            Based : constant String := (if Starts (S, "0x") then "16#" elsif Starts (S, "0o") then "8#"
              elsif Starts (S, "0b") then "2#" else "");
            N     : JSON.Number;
         begin
            if S = "" then
               Fail ((if Ended then "a value is missing" else "a value cannot start with """ & Peek & """"));
            elsif S in "inf" | "nan" then
               return +Whole;
            elsif S (S'First) not in '0' .. '9' then
               Fail ("unknown value " & Whole);
            elsif Contains (S, ":") or else (S'Length >= 10 and then S (S'First + 4) = '-'
              and then S (S'First + 7) = '-') then
               return +Whole;
            end if;
            if Based /= "" then
               N := JSON.Number'Value (Based & Clean (S (S'First + 2 .. S'Last)) & "#");
            else
               declare
                  C : constant String := Clean (S);
               begin
                  if C'Length > 1 and then C (C'First) = '0' and then C (C'First + 1) in '0' .. '9' then
                     Fail ("a number cannot start with 0: " & Whole);
                  elsif Ends (C, ".") or else Contains (C, ".e") or else Contains (C, ".E") then
                     Fail ("not a number: " & Whole);
                  end if;
                  N := JSON.Number'Value (C);
               end;
            end if;
            return JSON.To_Value (if Whole (Whole'First) = '-' then JSON."-" (N) else N);
         exception
            when Constraint_Error => Fail ("not a value: " & Whole);
         end;
      end Number_Or_Date;

      function Any_Value (Depth : Natural) return JSON.Value is
      begin
         if Depth > Max_Depth then
            Fail ("nested too deeply");
         end if;
         case Peek is
            when '"' | ''' =>
               return +Quoted (Multi => True);
            when '[' =>
               return R : constant JSON.Value := JSON.New_Array do
                  Skip;
                  loop
                     Lines;
                     exit when Peek = ']';
                     R.Append (Any_Value (Depth + 1));
                     Lines;
                     exit when Peek = ']';
                     if Peek /= ',' then
                        Fail ("a list needs "","" or ""]"" here");
                     end if;
                     Skip;
                  end loop;
                  Skip;
               end return;
            when '{' =>
               return R : constant JSON.Value := JSON.New_Object do
                  Skip;
                  Lines;
                  while Peek /= '}' loop
                     --  Names inside are only compared with each other, so a place of their own is enough
                     Assignment (R, "{" & At_Pos'Image & NUL, Depth + 1);
                     Lines;
                     exit when Peek = '}';
                     if Peek /= ',' then
                        Fail ("a table needs "","" or ""}"" here");
                     end if;
                     Skip;
                     Lines;
                  end loop;
                  Skip;
               end return;
            when others =>
               if (Next_Is ("true") and then Peek (4) not in 'a' .. 'z')
                 or else (Next_Is ("false") and then Peek (5) not in 'a' .. 'z') then
                  return R : constant JSON.Value := +(Peek = 't') do
                     Skip (if Peek = 't' then 4 else 5);
                  end return;
               end if;
               return Number_Or_Date;
         end case;
      end Any_Value;

      --  Where assignments go: the table of the latest header, and its path
      Table : JSON.Value := Root;
      Base  : Unbounded_String;

      --  [a.b] or [[a.b]]. Where a name on the way is an array of tables, its last table is meant; the path then gets
      --  the number of that table, so that each table of the array may have the same names in it.
      procedure Header is
         Many   : constant Boolean := Peek (1) = '[';
         Prefix : Unbounded_String;
      begin
         Skip (if Many then 2 else 1);
         declare
            K : constant Lists.Vector := Key;
         begin
            if Peek /= ']' or else (Many and then Peek (1) /= ']') then
               Fail ("""]"" is missing");
            end if;
            Skip (if Many then 2 else 1);
            Table := Root;
            for I in 1 .. K.Last_Index loop
               Prefix := To_Unbounded_String (Path (To_String (Prefix), K (I)));
               declare
                  Here : constant String := To_String (Prefix);
                  Last : constant Boolean := I = K.Last_Index;
               begin
                  if Closed.Contains (Here) then
                     Fail (K (I) & " already has a value");
                  elsif Last and then Many then
                     if not Table.Has (K (I)) then
                        Table.Set (K (I), JSON.New_Array);
                        Tables.Include (Here);
                     elsif not Tables.Contains (Here) then
                        Fail (K (I) & " is not a list");
                     end if;
                     Table.Get (K (I)).Append (JSON.New_Object);
                  elsif not Table.Has (K (I)) then
                     Table.Set (K (I), JSON.New_Object);
                  end if;
                  Table := Table.Get (K (I));
                  if Table.Kind = JSON.Array_Kind then
                     --  The names below belong to its latest table
                     Append (Prefix, Image (Table.Length) & NUL);
                     Table := Table.Item (Table.Length);
                  end if;
                  if Last and then not Many then
                     if Headers.Contains (Here) or else Tables.Contains (Here) then
                        Fail ("table " & Join (K, ".") & " is there twice");
                     end if;
                     Headers.Include (Here);
                  end if;
               end;
            end loop;
            Base := Prefix;
         end;
      end Header;

   begin
      if Next_Is (Character'Val (16#EF#) & Character'Val (16#BB#) & Character'Val (16#BF#)) then
         At_Pos := At_Pos + 3;
      end if;
      loop
         Lines;
         exit when Ended;
         if Peek = '[' then
            Header;
         else
            Assignment (Table, To_String (Base), 0);
         end if;
         End_Of_Line;
      end loop;
      return Root;
   end Parse;

end TOML;
