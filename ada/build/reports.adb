--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Long_Texts;
with Texts;                   use Texts;
with Unicode_Text;            use Unicode_Text;

package body Reports is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use type JSON.Number;
   package String_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);

   --  A place as GNAT writes it, main.adb:12:7. File_Last is the end of the name, Next the index behind the place.
   type Place is record
      Is_There        : Boolean := False;
      First, File_Last : Integer := 0;
      Line, Column    : JSON.Number := 0.0;
      Next            : Integer := 0;
   end record;

   function Number (Digit_Run : String) return JSON.Number is
      N : JSON.Number := 0.0;
   begin
      for C of Digit_Run loop
         N := 10.0 * N + JSON.Number (Character'Pos (C) - Character'Pos ('0'));
      end loop;
      return N;
   end Number;

   --  The place that begins exactly at From
   function Place_At (S : String; From : Integer) return Place is
      Colon, After_Line, After_Column : Integer := From;
   begin
      while Colon <= S'Last and then S (Colon) not in '/' | ':' and then Space_At (S, Colon) = 0 loop
         Colon := Colon + 1;
      end loop;
      if Colon = From or else not Is_At (S, ":", Colon) then
         return (others => <>);
      end if;
      After_Line := After_Digits (S, Colon + 1);
      if After_Line = Colon + 1 or else not Is_At (S, ":", After_Line) then
         return (others => <>);
      end if;
      After_Column := After_Digits (S, After_Line + 1);
      if After_Column = After_Line + 1 then
         return (others => <>);
      end if;
      return
        (Is_There  => True,
         First     => From,
         File_Last => Colon - 1,
         Line      => Number (S (Colon + 1 .. After_Line - 1)),
         Column    => Number (S (After_Line + 1 .. After_Column - 1)),
         Next      => After_Column);
   end Place_At;

   function Is_Source (File : String) return Boolean is
     (File'Length > 4 and then File (File'Last - 3 .. File'Last) in ".ads" | ".adb");

   --  "Name (spec)" or "Name (body)" with the first quote at I. Name_Last is 0 if that does not stand there; Next is
   --  the index behind it.
   procedure Read_Unit (S : String; I : Integer; Name_Last : out Natural; Is_Spec : out Boolean; Next : out Integer) is
      K : Integer := I + 1;
   begin
      while K <= S'Last and then S (K) /= '"' and then Space_At (S, K) = 0 loop
         K := K + 1;
      end loop;
      Is_Spec := Is_At (S, " (spec)""", K);
      Name_Last := (if K > I + 1 and then (Is_Spec or else Is_At (S, " (body)""", K)) then K - 1 else 0);
      Next := K + 8;
   end Read_Unit;

   Unknown_Unit : constant String := " is not a predefined library unit";

   --  Where the name in quotes ends with which Msg begins, if the message says that the runtime does not have this
   --  unit; else 0
   function Missing_Unit (Msg : String) return Natural is
      Quote : constant Natural := (if Is_At (Msg, """", Msg'First) then Find (Msg, """", Msg'First + 1) else 0);
   begin
      return (if Quote > Msg'First + 1 and then Is_At (Msg, Unknown_Unit, Quote + 1) then Quote - 1 else 0);
   end Missing_Unit;

   --  See "rule" in the specification; "" if there is none
   function Rule (Text : String) return String is
      Msg  : String renames Text;
      Low  : constant String := To_Lower (Text);
      I, K : Integer;

      --  Low begins at 1, Msg where the message begins in its line.
      Ahead : constant Integer := Msg'First - 1;

      function After_Word (From : Integer) return Integer is
         N : Integer := From;
      begin
         while N <= Msg'Last and then Is_Word (Msg (N)) loop
            N := N + 1;
         end loop;
         return N;
      end After_Word;

   begin
      I := Find (Low, "violation of ", Low'First);
      while I > 0 loop
         K := I + 13;
         if Is_At (Low, "implicit ", K) then
            K := K + 9;
         end if;
         if Is_At (Low, "restriction ", K) then
            K := K + 12;
            if Is_At (Low, """", K) then
               K := K + 1;
            end if;
            K := K + Ahead;
            if After_Word (K) > K then
               return Msg (K .. After_Word (K) - 1);
            end if;
         end if;
         I := Find (Low, "violation of ", I + 1);
      end loop;
      I := Find (Msg, "pragma Restrictions (", Msg'First);
      while I > 0 loop
         K := After_Word (I + 21);
         if K > I + 21 and then Is_At (Msg, ") in effect", K) then
            return Msg (I + 21 .. K - 1);
         end if;
         I := Find (Msg, "pragma Restrictions (", I + 1);
      end loop;
      if Missing_Unit (Msg) > 0 then
         return Msg (Msg'First + 1 .. Missing_Unit (Msg));
      end if;
      if Is_At (Msg, "file s-", Msg'First) then
         K := After_Word (Msg'First + 7);
         if K > Msg'First + 7 and then Is_At (Msg, ".ads not found", K) then
            return Msg (Msg'First + 5 .. K - 1);
         end if;
      end if;
      return "";
   end Rule;

   --  Without the remarks in brackets that name the option behind a warning
   function Without_Tags (Msg : String) return String is
      R     : Unbounded_String;
      I     : Integer := Msg'First;
      Close : Natural;
   begin
      while I <= Msg'Last loop
         Close := (if Is_At (Msg, " [", I) then Find (Msg, "]", I + 2) else 0);
         if Close > 0
           and then (Is_At (Msg, "-gnat", I + 2)
                     or else Msg (I + 2 .. Close - 1) in "enabled by default" | "restriction warning"
                       | "warning-as-error")
         then
            I := Close + 1;
         else
            Append (R, Msg (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (R);
   end Without_Tags;

   --  Without the parts that say in which line, or where in the runtime, something is declared. Between S (I) and the
   --  result stands such a part; it is I if there is none.
   function After_Location (S : String; I : Integer) return Integer is
      K : Integer := I;

      --  At " at line 12" or " at a-b.ads:3", with or without a column
      function After_At (From : Integer) return Integer is
         N : Integer := From + 4;
         D : Integer;
      begin
         if not Is_At (S, " at ", From) then
            return From;
         elsif Is_At (S, "line ", N) and then After_Digits (S, N + 5) > N + 5 then
            return After_Digits (S, N + 5);
         end if;
         while N <= S'Last and then S (N) /= ':' and then Space_At (S, N) = 0 loop
            N := N + 1;
         end loop;
         D := After_Digits (S, N + 1);
         if not Is_Source (S (From + 4 .. N - 1)) or else not Is_At (S, ":", N) or else D = N + 1 then
            return From;
         end if;
         return (if Is_At (S, ":", D) and then After_Digits (S, D + 1) > D + 1 then After_Digits (S, D + 1) else D);
      end After_At;

   begin
      if Is_At (S, " defined", I) then
         K := I + 8;
      elsif Is_At (S, " declared", I) then
         K := I + 9;
      end if;
      return (if After_At (K) > K then After_At (K) else I);
   end After_Location;

   Unsupported : constant String := "the runtime of this board does not support this";

   --  Is a restriction of the runtime itself violated? Restrictions that the program sets have another place.
   function Is_Of_Runtime (Low : String) return Boolean is
      I : Natural := Find (Low, "violation of restriction ", Low'First);
      E : Integer;
   begin
      if I > 0 then
         I := Find (Low, " at ", I + 25);
         while I > 0 loop
            E := After_Visible (Low, I + 4) - 1;
            if Find (Low (I + 4 .. E), "gnat.adc", I + 4) > 0 or else Find (Low (I + 4 .. E), "system.ads", I + 4) > 0
            then
               return True;
            end if;
            I := Find (Low, " at ", I + 1);
         end loop;
      end if;
      return False;
   end Is_Of_Runtime;

   function Plain (Msg : String) return String is
      Low : constant String := To_Lower (Msg);
      R   : Unbounded_String;
      I   : Integer := Msg'First;
   begin
      if Find (Low, "configurable run-time mode", Low'First) > 0 or else Is_Of_Runtime (Low) then
         return Unsupported;
      elsif Missing_Unit (Msg) > 0 then
         return Plain ("the runtime of this board has no " & Msg (Msg'First + 1 .. Missing_Unit (Msg)));
      end if;
      while I <= Msg'Last loop
         if After_Location (Msg, I) > I then
            I := After_Location (Msg, I);
         else
            Append (R, Msg (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (R);
   end Plain;

   --  The file that needs the missing unit: the last one in the chain of units that GNAT lists, or ""
   function Needed_By (Msg : String) return String is
      I         : Natural;
      Name_Last : Natural;
      Is_Spec   : Boolean;
      Next      : Integer;
      Result    : Unbounded_String;
   begin
      if Find (Msg, Unknown_Unit (2 .. Unknown_Unit'Last), Msg'First) = 0 then
         return "";
      end if;
      I := Find (Msg, """", Msg'First);
      while I > 0 loop
         Read_Unit (Msg, I, Name_Last, Is_Spec, Next);
         if Name_Last > 0 and then Is_At (Msg, " depends on", Next) then
            Result := To_Unbounded_String (File_Name (Msg (I + 1 .. Name_Last), Is_Spec));
            I := Find (Msg, """", Next);
         else
            I := Find (Msg, """", I + 1);
         end if;
      end loop;
      return To_String (Result);
   end Needed_By;

   --------------
   -- Messages --
   --------------

   type Message is record
      File, Text, Rule : Unbounded_String;
      Line, Column     : JSON.Number;
      Is_Error         : Boolean;
   end record;
   package Message_Vectors is new Ada.Containers.Vectors (Positive, Message);

   --  [folder/]file:line:column: [severity: ]text. Found is False for every other line.
   procedure Read_Line (L : String; M : out Message; Found : out Boolean) is
      P : Place;

      procedure Try (From : Integer) is
      begin
         P := Place_At (L, From);
         P.Is_There := P.Is_There and then Is_Source (L (From .. P.File_Last)) and then Is_At (L, ": ", P.Next);
      end Try;

      Text : Integer;
   begin
      Found := False;
      --  Ends of lines for JavaScript, which the text of a message must not have
      if Find (L, [1 => ASCII.CR], L'First) > 0
        or else Find (L, Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A8#), L'First) > 0
        or else Find (L, Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A9#), L'First) > 0
      then
         return;
      end if;
      for I in reverse L'Range loop
         if L (I) = '/' then
            Try (I + 1);
            exit when P.Is_There;
         end if;
      end loop;
      if not P.Is_There then
         Try (L'First);
      end if;
      if not P.Is_There then
         return;
      end if;
      Text := P.Next + 2;
      M.Is_Error := True;
      if Is_At (L, "error: ", Text) then
         Text := Text + 7;
      else
         for Severity of String_Vectors.Vector'["warning: ", "info: ", "low: ", "medium: ", "high: ", "(style): "] loop
            if Is_At (L, Severity, Text) then
               Text := Text + Severity'Length;
               M.Is_Error := False;
               exit;
            end if;
         end loop;
      end if;
      M.File := To_Unbounded_String (L (P.First .. P.File_Last));
      M.Line := P.Line;
      M.Column := P.Column;
      M.Text := To_Unbounded_String (Without_Tags (L (Text .. L'Last)));
      M.Rule := To_Unbounded_String (Rule (L (Text .. L'Last)));
      Found := True;
   end Read_Line;

   function New_Message (File : String; Line, Column : JSON.Number; Is_Error : Boolean; Text : String) return JSON.Value
   is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("file", File);
         R.Set ("line", JSON.To_Value (Line));
         R.Set ("col", JSON.To_Value (Column));
         R.Set ("severity", (if Is_Error then "error" else "warning"));
         R.Set ("msg", Text);
      end return;
   end New_Message;

   function Messages (Output : String) return JSON.Value is
      List  : Message_Vectors.Vector;
      M     : Message;
      Found : Boolean;
      From  : Integer := Output'First;
      Next  : Natural;
   begin
      while From <= Output'Last loop
         Next := Find (Output, [1 => LF], From);
         if Next = 0 then
            Next := Output'Last + 1;
         end if;
         Read_Line (Output (From .. Next - 1), M, Found);
         if Found then
            if not List.Is_Empty
              and then List.Last_Element.File = M.File
              and then List.Last_Element.Line = M.Line
              and then List.Last_Element.Column = M.Column
              and then List.Last_Element.Is_Error = M.Is_Error
            then
               declare
                  Last : Message renames List.Reference (List.Last_Index);
               begin
                  Append (Last.Text, ", " & M.Text);
                  --  A restriction or a package says more than a file of the runtime.
                  if Last.Rule = ""
                    or else (M.Rule /= "" and then Is_At (To_String (Last.Rule), "s-", 1))
                  then
                     Last.Rule := M.Rule;
                  end if;
               end;
            else
               List.Append (M);
            end if;
         end if;
         From := Next + 1;
      end loop;
      return All_Of_Them : constant JSON.Value := JSON.New_Array do
         for M of List loop
            declare
               Text : constant String := To_String (M.Text);
               By   : constant String := Needed_By (Text);
               One  : constant JSON.Value :=
                 New_Message (To_String (M.File), M.Line, M.Column, M.Is_Error, Plain (Text));
            begin
               if M.Rule /= "" then
                  One.Set ("rule", To_String (M.Rule));
               end if;
               if By /= "" then
                  One.Set ("by", By);
               end if;
               All_Of_Them.Append (One);
            end;
         end loop;
      end return;
   end Messages;

   function Has_Error (List : JSON.Value) return Boolean is
     (for some I in 1 .. List.Length => List.Item (I).Str ("severity") = "error");

   -----------------
   -- Explanation --
   -----------------

   --  The line where the unit in a file begins, or 1
   function Line_Of_Unit (Source : String) return JSON.Number is
      Line : JSON.Number := 1.0;
      From : Integer := Source'First;
      Next : Natural;

      procedure Skip_Space (S : String; I : in out Integer) is
      begin
         while Space_At (S, I) > 0 loop
            I := I + Space_At (S, I);
         end loop;
      end Skip_Space;

      function Begins_Unit (L : String) return Boolean is
         I : Integer := L'First;
         K : Integer;

         function Is_Word_At (Word : String; At_Index : Integer) return Boolean is
           (Is_At (L, Word, At_Index)
              and then (At_Index + Word'Length > L'Last or else not Is_Word (L (At_Index + Word'Length))));
      begin
         Skip_Space (L, I);
         if Is_At (L, "private", I) then
            K := I + 7;
            Skip_Space (L, K);
            if K > I + 7 then
               I := K;
            end if;
         end if;
         return
           Is_Word_At ("package", I)
           or else Is_Word_At ("procedure", I)
           or else Is_Word_At ("function", I)
           or else Is_Word_At ("generic", I);
      end Begins_Unit;

   begin
      while From <= Source'Last loop
         Next := Find (Source, [1 => LF], From);
         if Next = 0 then
            Next := Source'Last + 1;
         end if;
         if Begins_Unit (To_Lower (Source (From .. Next - 1))) then
            return Line;
         end if;
         Line := Line + 1.0;
         From := Next + 1;
      end loop;
      return 1.0;
   end Line_Of_Unit;

   --  The file of which the compiler says that it is a spec alone; "" if it does not say so
   function Lonely_Spec (Output : String) return String is
      Start : constant String := "cannot generate code for file ";
      I     : Natural := Find (Output, Start, Output'First);
      E     : Integer;
   begin
      while I > 0 loop
         E := After_Visible (Output, I + Start'Length);
         if E > I + Start'Length and then Is_At (Output, " (package spec)", E) then
            return Output (I + Start'Length .. E - 1);
         end if;
         I := Find (Output, Start, I + 1);
      end loop;
      return "";
   end Lonely_Spec;

   --  Where the compiler broke down
   function Place_Of_Bug (Output : String) return Place is
      Start : constant String := "Error detected at ";
      Bug   : constant Natural := Find (Output, "GNAT BUG DETECTED", Output'First);
      I     : Natural := (if Bug = 0 then 0 else Find (Output, Start, Bug + 17));
      P     : Place;
   begin
      while I > 0 loop
         for K in reverse I + Start'Length .. After_Visible (Output, I + Start'Length) - 1 loop
            if Output (K) = '/' then
               P := Place_At (Output, K + 1);
               exit when P.Is_There;
            end if;
         end loop;
         if not P.Is_There then
            P := Place_At (Output, I + Start'Length);
         end if;
         exit when P.Is_There;
         I := Find (Output, Start, I + 1);
      end loop;
      return P;
   end Place_Of_Bug;

   --  The files of the program that take part in a circle of the binder, each once
   function Circle (Output : String; Sources : Text_Maps.Map) return String_Vectors.Vector is
      I         : Natural := Find (Output, "unit """, Output'First);
      Name_Last : Natural;
      Is_Spec   : Boolean;
      Next      : Integer;
   begin
      return Files : String_Vectors.Vector do
         while I > 0 loop
            Read_Unit (Output, I + 5, Name_Last, Is_Spec, Next);
            if Name_Last > 0 then
               declare
                  File : constant String := File_Name (Output (I + 6 .. Name_Last), Is_Spec);
               begin
                  if Sources.Contains (File) and then not Files.Contains (File) then
                     Files.Append (File);
                  end if;
               end;
            end if;
            I := Find (Output, "unit """, I + 1);
         end loop;
      end return;
   end Circle;

   function Joined (List : String_Vectors.Vector) return String is
      R : Unbounded_String;
   begin
      for S of List loop
         Append (R, (if R = "" then "" else ", ") & S);
      end loop;
      return To_String (R);
   end Joined;

   function Explanation (Output : String; Sources : Text_Maps.Map) return JSON.Value is
      Spec : constant String := Lonely_Spec (Output);
      Bug  : constant Place := Place_Of_Bug (Output);

      function Only (M : JSON.Value) return JSON.Value is
      begin
         return List : constant JSON.Value := JSON.New_Array do
            List.Append (M);
         end return;
      end Only;

      function At_Unit (File, Text : String) return JSON.Value is
        (Only (New_Message (File, Line_Of_Unit (Sources (File)), 1.0, True, Text)));
   begin
      if Spec /= "" and then Sources.Contains (Spec) then
         return At_Unit (Spec, "this package needs a body");
      elsif Bug.Is_There and then Sources.Contains (Output (Bug.First .. Bug.File_Last)) then
         return
           Only
             (New_Message
                (Output (Bug.First .. Bug.File_Last), Bug.Line, Bug.Column, True,
                 "the compiler fails on this with an internal error; that is a fault of the compiler, so try to write "
                 & "it differently"));
      elsif Find (Output, "Elaboration circularity detected", Output'First) > 0 then
         declare
            Files, Units : String_Vectors.Vector;
         begin
            Files := Circle (Output, Sources);
            for F of Files loop
               if not Units.Contains (Base (F)) then
                  Units.Append (Base (F));
               end if;
            end loop;
            if not Files.Is_Empty then
               return
                 At_Unit
                   (Files.First_Element,
                    "the packages need each other already while the program starts: " & Joined (Units));
            end if;
         end;
      end if;
      return JSON.Null_Value;
   end Explanation;

   ------------
   -- Misfit --
   ------------

   --  will not fit in region 'flash': overflowed by 12 bytes. Text is the sentence about the largest one, or "".
   function Overflow (Output : String) return String is
      Start  : constant String := "will not fit in region '";
      Middle : constant String := "': overflowed by ";
      I      : Natural := Find (Output, Start, Output'First);
      K, E   : Integer;
      Most   : JSON.Number := -1.0;
      In_RAM : Boolean := False;
   begin
      while I > 0 loop
         K := I + Start'Length;
         while K <= Output'Last and then Is_Word (Output (K)) loop
            K := K + 1;
         end loop;
         E := After_Digits (Output, K + Middle'Length);
         if K > I + Start'Length
           and then Is_At (Output, Middle, K)
           and then E > K + Middle'Length
           and then Is_At (Output, " bytes", E)
           and then Number (Output (K + Middle'Length .. E - 1)) > Most
         then
            Most := Number (Output (K + Middle'Length .. E - 1));
            In_RAM :=
              Find (Output (I + Start'Length .. K - 1), "data", I + Start'Length) > 0
              or else Find (Output (I + Start'Length .. K - 1), "ram", I + Start'Length) > 0;
         end if;
         I := Find (Output, Start, I + 1);
      end loop;
      return
        (if Most < 0.0 then ""
         else "The program needs " & Grouped (Most) & " bytes more " & (if In_RAM then "RAM" else "flash")
           & " than there are.");
   end Overflow;

   --  What the linker scripts of the runtimes check on their own, in their words; in which case there is no number.
   function Too_Large (Output : String) return String is
     (if Overflow (Output) /= "" then Overflow (Output)
      elsif Find (Output, "not enough memory: reduce the stacks", Output'First) > 0
      then "The variables and stacks of the program need more RAM than there is."
      elsif Find (Output, "too large for Memory=ram", Output'First) > 0
      then "The program needs more RAM than the board can load a program into."
      elsif Find (Output, "the program is larger than the", Output'First) > 0
      then "The program needs more flash than there is."
      else "");

   --  Symbols that no library has, each once
   function Undefined (Output : String) return String_Vectors.Vector is
      Start : constant String := "undefined symbol: ";
      I     : Natural := Find (Output, Start, Output'First);
      E     : Integer;
   begin
      return List : String_Vectors.Vector do
         while I > 0 loop
            E := After_Visible (Output, I + Start'Length);
            if E > I + Start'Length and then not List.Contains (Output (I + Start'Length .. E - 1)) then
               List.Append (Output (I + Start'Length .. E - 1));
            end if;
            I := Find (Output, Start, E);
         end loop;
      end return;
   end Undefined;

   --  blip, or Machine.Start from _ada_ and machine__start: two underscores behind a letter are a dot in Ada
   function Ada_Name (Symbol : String) return String is
      S : constant String := Without_Start (Symbol, "_ada_");
      R : Unbounded_String;
      I : Integer := S'First;
   begin
      while I <= S'Last loop
         if I > S'First and then Is_Word (S (I - 1)) and then Is_At (S, "__", I) then
            Append (R, '.');
            I := I + 2;
         else
            Append (R, S (I));
            I := I + 1;
         end if;
      end loop;
      return To_String (R);
   end Ada_Name;

   function Misfit (Output : String) return JSON.Value is

      function Said (Title, Text : String) return JSON.Value is
      begin
         return R : constant JSON.Value := JSON.New_Object do
            R.Set ("title", Title);
            R.Set ("text", Text);
         end return;
      end Said;

      Missing     : constant String_Vectors.Vector := Undefined (Output);
      Names       : String_Vectors.Vector;
      Unavailable : constant String := "Not available on this board";
   begin
      if Too_Large (Output) /= "" then
         return Said ("Too large", Too_Large (Output));
      elsif Missing.Is_Empty then
         return JSON.Null_Value;
      elsif (for some S of Missing => Is_At (S, "__sync_", S'First) or else Is_At (S, "__atomic_", S'First)) then
         return Said (Unavailable, "The program uses Atomic objects in a way this processor cannot do.");
      end if;
      for S of Missing loop
         exit when Natural (Names.Length) = 3;
         Names.Append (Ada_Name (S));
      end loop;
      return
        Said
          (Unavailable,
           "The library for this board does not contain " & Joined (Names) & ", which the program uses.");
   end Misfit;

end Reports;
