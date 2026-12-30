--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Latin_1; use Ada.Characters.Latin_1;
with Long_Texts;

--  Reads and evaluates in one pass, by recursive descent: project files have no loops, and a name is declared before it
--  is used. Branches of a case that are not taken are read too, without effect, to get past them.
package body Projects is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Texts;
   use type JSON.Kinds;
   use type JSON.Value;

   type JSON_Pair is array (1 .. 2) of JSON.Value;
   type Token_Kinds is (Word, Text_Literal, Symbol, Ending);

   --  Text in words, strings and symbols. A Reader always stands on a token, and Next goes on to the one after it.
   package Scanner is
      type Reader (Length : Natural) is record
         Text       : String (1 .. Length);
         First      : Positive := 1;             --  of the token
         Last       : Natural := 0;
         Line       : Positive := 1;
         Kind       : Token_Kinds := Ending;
      end record;
      procedure Next (R : in out Reader);
      function Image (R : Reader) return String is (R.Text (R.First .. R.Last));
      function Is_Word (R : Reader; W : String) return Boolean is (R.Kind = Word and then Lower (Image (R)) = W);
      function Is_Symbol (R : Reader; S : String) return Boolean is (R.Kind = Symbol and then Image (R) = S);
      procedure Fail (R : Reader; Message : String) with No_Return;
      procedure Expect (R : in out Reader; S : String);     --  a word or symbol, which is skipped
      function Take_Text (R : in out Reader) return String;
      function Take_Word (R : in out Reader) return String; --  in lower case
      function Open (Text : String) return Reader;
   end Scanner;

   package body Scanner is
      function Open (Text : String) return Reader is
      begin
         return R : Reader (Text'Length) do
            R.Text := Text;
            Next (R);
         end return;
      end Open;

      procedure Fail (R : Reader; Message : String) is
      begin
         raise Error with "line" & R.Line'Image & ": " & Message;
      end Fail;

      procedure Next (R : in out Reader) is
         I : Positive := R.Last + 1;
         function At_Char (P : Positive) return Character is (if P <= R.Length then R.Text (P) else NUL);
      begin
         loop
            if At_Char (I) in ' ' | HT | CR | LF then
               if At_Char (I) = LF then
                  R.Line := R.Line + 1;
               end if;
               I := I + 1;
            elsif At_Char (I) = '-' and then At_Char (I + 1) = '-' then
               while I <= R.Length and then R.Text (I) /= LF loop
                  I := I + 1;
               end loop;
            else
               exit;
            end if;
         end loop;
         R.First := I;
         if I > R.Length then
            R.Kind := Ending;
            R.Last := I - 1;
            return;
         end if;
         case R.Text (I) is
            when 'a' .. 'z' | 'A' .. 'Z' =>
               while At_Char (I) in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' loop
                  I := I + 1;
               end loop;
               R.Kind := Word;
               R.Last := I - 1;
            when '"' =>
               loop
                  I := I + 1;
                  if I > R.Length or else R.Text (I) = LF then
                     Fail (R, "a string does not end on its line");
                  elsif R.Text (I) = '"' then
                     exit when At_Char (I + 1) /= '"';
                     I := I + 1;
                  end if;
               end loop;
               R.Kind := Text_Literal;
               R.Last := I;
            when others =>
               R.Kind := Symbol;
               R.Last := (if R.Text (I) & At_Char (I + 1) in ":=" | "=>" then I + 1 else I);
         end case;
      end Next;

      procedure Expect (R : in out Reader; S : String) is
      begin
         if not (Is_Word (R, S) or else Is_Symbol (R, S)) then
            Fail (R, """" & S & """ expected before """ & Image (R) & """");
         end if;
         Next (R);
      end Expect;

      function Take_Text (R : in out Reader) return String is
         T : constant String := (if R.Kind = Text_Literal then
           Replace (R.Text (R.First + 1 .. R.Last - 1), """""", """") else "");
      begin
         if R.Kind /= Text_Literal then
            Fail (R, "a string is expected before """ & Image (R) & """");
         end if;
         Next (R);
         return T;
      end Take_Text;

      function Take_Word (R : in out Reader) return String is
         T : constant String := Lower (Image (R));
      begin
         if R.Kind /= Word then
            Fail (R, "a name is expected before """ & Image (R) & """");
         end if;
         Next (R);
         return T;
      end Take_Word;
   end Scanner;
   use Scanner;

   --  The with clauses. Names gets the files.
   procedure Context (R : in out Reader; Names : in out Lists.Vector) is
   begin
      loop
         if Is_Word (R, "limited") then
            Next (R);
         end if;
         exit when not Is_Word (R, "with");
         Next (R);
         loop
            Names.Append (Take_Text (R));
            exit when not Is_Symbol (R, ",");
            Next (R);
         end loop;
         Expect (R, ";");
      end loop;
   end Context;

   function Dotted (R : in out Reader) return String is       --  A.B.C
      function Rest (S : String) return String is
      begin
         if not Is_Symbol (R, ".") then
            return S;
         end if;
         Next (R);
         return Rest (S & "." & Take_Word (R));
      end Rest;
   begin
      return Rest (Take_Word (R));
   end Dotted;

   --  From the qualifier to "is". Name is in lower case; Kind and Extends are "" if they are missing.
   procedure Heading (R : in out Reader; Kind, Name, Extends : out JSON.Value) is
      Qualifier : JSON.Value := +"";
   begin
      while R.Kind = Word and then not Is_Word (R, "project") loop
         Qualifier := +(Trim (Qualifier.Str & " " & Take_Word (R)));
      end loop;
      Expect (R, "project");
      Kind := Qualifier;
      Name := +Dotted (R);
      Extends := +"";
      if Is_Word (R, "extends") then
         Next (R);
         if Is_Word (R, "all") then
            Next (R);
         end if;
         Extends := +Take_Text (R);
      end if;
      Expect (R, "is");
   end Heading;

   function Withs (Text : String) return Lists.Vector is
      R                   : Reader := Open (Text);
      L                   : Lists.Vector;
      Kind, Name, Extends : JSON.Value;
   begin
      Context (R, L);
      Heading (R, Kind, Name, Extends);
      if Extends.Str /= "" then
         L.Append (Extends.Str);
      end if;
      return L;
   end Withs;

   function New_Scope return JSON.Value is
   begin
      return S : constant JSON.Value := JSON.New_Object do
         S.Set ("variables", JSON.New_Object);
         S.Set ("attributes", JSON.New_Object);
      end return;
   end New_Scope;

   function Read (Text, Folder : String; Known, Externals : JSON.Value) return JSON.Value is
      R       : Reader := Open (Text);
      Ignored : Lists.Vector;
      This    : constant JSON.Value := New_Scope;
      Scope   : JSON.Value := This;              --  the project or one of its packages

      Kind, Name, Extends : JSON.Value;

      --  Text joined to text, or to a list; null if a part is unknown
      function Joined (L, R : JSON.Value) return JSON.Value is
      begin
         if L.Is_Null or else R.Is_Null then
            return JSON.Null_Value;
         elsif L.Kind = JSON.String_Kind and then R.Kind = JSON.String_Kind then
            return +(L.Str & R.Str);
         end if;
         return A : constant JSON.Value := JSON.New_Array do
            for V of JSON_Pair'[L, R] loop
               if V.Kind = JSON.Array_Kind then
                  for I in 1 .. V.Length loop
                     A.Append (V.Item (I));
                  end loop;
               else
                  A.Append (V);
               end if;
            end loop;
         end return;
      end Joined;

      --  The project or package a prefix stands for; null if it is not known
      function Prefixed (P : String) return JSON.Value is
         Packages : constant JSON.Value := This.Get ("packages");
      begin
         if P = "" then
            return Scope;
         elsif P in "project" | Name.Str then
            return This;
         elsif Packages.Has (P) then
            return Packages.Get (P);
         elsif Known.Has (P) then
            return Known.Get (P);
         end if;
         for I in reverse P'Range loop           --  Project.Package
            if P (I) = '.' and then Known.Has (P (P'First .. I - 1)) then
               return Known.Get (P (P'First .. I - 1)).Get ("packages").Get (P (I + 1 .. P'Last));
            end if;
         end loop;
         return JSON.Null_Value;
      end Prefixed;

      --  The value of a name with or without a prefix. Without one, it is looked for in the package around, then in the
      --  project.
      function Variable (Full : String) return JSON.Value is
         Dot : Natural := 0;
      begin
         for I in Full'Range loop
            if Full (I) = '.' then
               Dot := I;
            end if;
         end loop;
         declare
            Short : String renames Full ((if Dot = 0 then Full'First else Dot + 1) .. Full'Last);
            From  : constant JSON.Value := Prefixed (if Dot = 0 then "" else Full (Full'First .. Dot - 1));
         begin
            if From.Is_Null then
               return JSON.Null_Value;
            elsif Dot = 0 and then not From.Get ("variables").Has (Short) then
               return This.Get ("variables").Get (Short);
            end if;
            return From.Get ("variables").Get (Short);
         end;
      end Variable;

      --  The value of Prefix'Full, where Full has its index: name(index). If it was not set, the answer is "." for
      --  Source_Dirs, null for other folders and the target, and else an empty list, also where a string is expected.
      --  Project_Dir has the folder of the project that Prefix stands for, which may be another one than this.
      function Attribute (Prefix, Full : String) return JSON.Value is
         From : constant JSON.Value := Prefixed (Prefix);
      begin
         if From.Is_Null then
            return JSON.Null_Value;
         elsif Full = "project_dir" then
            return From.Get ("folder");
         elsif Full = "name" then
            return From.Get ("name");
         elsif From.Get ("attributes").Has (Full) then
            return From.Get ("attributes").Get (Full);
         elsif Full = "source_dirs" then
            return R : constant JSON.Value := JSON.New_Array do
               R.Append (JSON."+" ("."));
            end return;
         elsif Full in "object_dir" | "exec_dir" | "library_dir" | "target" then
            return JSON.Null_Value;
         else
            return JSON.New_Array;
         end if;
      end Attribute;

      function Expression return JSON.Value;

      --  The functions of project files, with their arguments still to be read. Null for others, or if the first
      --  argument is not known. A separator that is missing, unknown or empty counts as a blank.
      function Call (Name : String) return JSON.Value is
         A : constant JSON.Value := JSON.New_Array;
      begin
         if Is_Symbol (R, "(") then
            Next (R);
            loop
               A.Append (Expression);
               exit when not Is_Symbol (R, ",");
               Next (R);
            end loop;
            Expect (R, ")");
         end if;
         if A.Length = 0 or else A.Item (1).Kind /= JSON.String_Kind then
            return JSON.Null_Value;
         elsif Name = "external" then
            return (if Externals.Has (A.Item (1).Str) then Externals.Get (A.Item (1).Str)
              elsif A.Length = 2 then A.Item (2) else JSON.Null_Value);
         elsif Name in "split" | "external_as_list" then
            return L : constant JSON.Value := JSON.New_Array do
               declare
                  S : constant String :=
                    (if Name = "split" then A.Item (1).Str elsif Externals.Has (A.Item (1).Str) then
                      Externals.Str (A.Item (1).Str) else "");
                  By : constant String := (if A.Length = 2 and then A.Item (2).Kind = JSON.String_Kind then
                    A.Item (2).Str else " ");
               begin
                  for P of Split (S, (if By = "" then " " else By)) loop
                     L.Append (+P);
                  end loop;
               end;
            end return;
         elsif Name = "lower" then
            return +Lower (A.Item (1).Str);
         elsif Name = "upper" then
            return +Upper (A.Item (1).Str);
         end if;
         return JSON.Null_Value;
      end Call;

      --  A string, a list, an attribute, a function or a variable. A list with an unknown element is unknown.
      function Term return JSON.Value is
      begin
         if R.Kind = Text_Literal then
            return +Take_Text (R);
         elsif Is_Symbol (R, "(") then
            Next (R);
            declare
               L     : JSON.Value := JSON.New_Array;
               Whole : Boolean := True;
            begin
               while not Is_Symbol (R, ")") loop
                  declare
                     X : constant JSON.Value := Expression;
                  begin
                     if X.Is_Null then
                        Whole := False;
                     else
                        L := Joined (L, X);
                     end if;
                  end;
                  exit when not Is_Symbol (R, ",");
                  Next (R);
               end loop;
               Expect (R, ")");
               return (if Whole then L else JSON.Null_Value);
            end;
         end if;
         declare
            N : constant String := Dotted (R);
         begin
            if Is_Symbol (R, "'") then
               Next (R);
               declare
                  A : constant String := Take_Word (R);
               begin
                  if Is_Symbol (R, "(") then
                     Next (R);
                     declare
                        Index : constant JSON.Value := Expression;
                     begin
                        Expect (R, ")");
                        return (if Index.Kind = JSON.String_Kind then Attribute (N, A & "(" & Lower (Index.Str) & ")")
                          else JSON.Null_Value);
                     end;
                  end if;
                  return Attribute (N, A);
               end;
            elsif Is_Symbol (R, "(") or else N in "external" | "external_as_list" then
               return Call (N);
            end if;
            return Variable (N);
         end;
      end Term;

      function Expression return JSON.Value is
         V : JSON.Value := Term;
      begin
         while Is_Symbol (R, "&") loop
            Next (R);
            V := Joined (V, Term);
         end loop;
         return V;
      end Expression;

      --  Up to "end" or "when". Without Active, what is read has no effect.
      procedure Declarations (Active : Boolean) is

         procedure Attribute_Declaration is
            A : constant String := Take_Word (R);
            procedure Give (Full : String) is
            begin
               Expect (R, "use");
               declare
                  V : constant JSON.Value := Expression;
               begin
                  if Is_Word (R, "at") then      --  several units in one file
                     while not Is_Symbol (R, ";") and then R.Kind /= Ending loop
                        Next (R);
                     end loop;
                     if Active then
                        Scope.Get ("attributes").Set (Full, JSON.Null_Value);
                     end if;
                  elsif Active then
                     Scope.Get ("attributes").Set (Full, V);
                  end if;
               end;
               Expect (R, ";");
            end Give;
         begin
            if Is_Symbol (R, "(") then
               Next (R);
               declare
                  Index : constant JSON.Value := (if Is_Word (R, "others") then +Take_Word (R) else Expression);
               begin
                  Expect (R, ")");
                  Give (A & "(" & (if Index.Kind = JSON.String_Kind then Lower (Index.Str) else "?") & ")");
               end;
            else
               Give (A);
            end if;
         end Attribute_Declaration;

         procedure Package_Declaration is
            P : constant String := Take_Word (R);
            S : JSON.Value := New_Scope;
            procedure Copy is                   --  what a package takes over from another project's package
               From : constant JSON.Value := Prefixed (Dotted (R));
            begin
               if From.Kind = JSON.Object_Kind then
                  S := New_Scope;
                  for I in 1 .. From.Get ("attributes").Length loop
                     S.Get ("attributes").Set (From.Get ("attributes").Name (I), From.Get ("attributes").Item (I));
                  end loop;
               elsif P = "naming" then           --  an exception without a value, which Sources refuses
                  S.Get ("attributes").Set ("unknown", JSON.Null_Value);
               end if;
            end Copy;
         begin
            if Is_Word (R, "renames") then
               Next (R);
               Copy;
               This.Get ("packages").Set (P, S);
               Expect (R, ";");
               return;
            elsif Is_Word (R, "extends") then
               Next (R);
               Copy;
            end if;
            Expect (R, "is");
            if Active then
               This.Get ("packages").Set (P, S);
            end if;
            Scope := S;
            Declarations (Active);
            Scope := This;
            Expect (R, "end");
            Expect (R, P);
            Expect (R, ";");
         end Package_Declaration;

         --  With a value that is not known no branch is taken, and unknown_case says so.
         procedure Case_Construction is
            On   : constant JSON.Value := Expression;
            Done : Boolean := not Active or else On.Kind /= JSON.String_Kind;
         begin
            if Active and then On.Kind /= JSON.String_Kind then
               Scope.Set ("unknown_case", R.Line);
            end if;
            Expect (R, "is");
            while Is_Word (R, "when") loop
               Next (R);
               declare
                  Hit : Boolean := False;
               begin
                  loop
                     if Is_Word (R, "others") then
                        Hit := True;
                        Next (R);
                     else
                        Hit := (Take_Text (R) = (if On.Kind = JSON.String_Kind then On.Str else "")) or Hit;
                     end if;
                     exit when not Is_Symbol (R, "|");
                     Next (R);
                  end loop;
                  Expect (R, "=>");
                  Declarations (Active and then Hit and then not Done);   --  the first branch that fits
                  Done := Done or else Hit;
               end;
            end loop;
            Expect (R, "end");
            Expect (R, "case");
            Expect (R, ";");
         end Case_Construction;

         V : JSON.Value;
      begin
         while not Is_Word (R, "end") and then not Is_Word (R, "when") loop
            if Is_Word (R, "for") then
               Next (R);
               Attribute_Declaration;
            elsif Is_Word (R, "package") then
               Next (R);
               Package_Declaration;
            elsif Is_Word (R, "case") then
               Next (R);
               Case_Construction;
            elsif Is_Word (R, "null") then
               Next (R);
               Expect (R, ";");
            elsif Is_Word (R, "type") then
               Next (R);
               V := +Take_Word (R);
               Expect (R, "is");
               V := Expression;
               Expect (R, ";");
            else
               declare
                  N : constant String := Take_Word (R);
               begin
                  if Is_Symbol (R, ":") then
                     Next (R);
                     V := +Dotted (R);
                  end if;
                  Expect (R, ":=");
                  V := Expression;
                  if Active then
                     Scope.Get ("variables").Set (N, V);
                  end if;
                  Expect (R, ";");
               end;
            end if;
         end loop;
      end Declarations;

   begin
      Context (R, Ignored);
      Heading (R, Kind, Name, Extends);
      This.Set ("name", Name);
      This.Set ("kind", Kind);
      This.Set ("extends", Extends);
      This.Set ("folder", Root & (if Folder = "" then "" else Folder & "/"));
      This.Set ("packages", JSON.New_Object);
      Declarations (Active => True);
      Expect (R, "end");
      Known.Set (Name.Str, This);
      return This;
   end Read;

end Projects;
