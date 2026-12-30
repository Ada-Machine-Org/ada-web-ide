--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with JSON.Files;
with Long_Texts;

package body Storage.Manifests is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   --  Above the comments of the IDE, when they are added to a manifest that has none
   Heading : constant String := "# Read by the IDE only";

   --  S without the quotes, if a pair encloses it. Escapes are not resolved.
   function Unquoted (S : String) return String is
     (if S'Length >= 2 and then S (S'First) in '"' | ''' and then S (S'Last) = S (S'First) then S (S'First + 1 .. S'Last - 1) else S);

   --  The two sides of "key = value". Key is "" if the line is something else, Value if there is no "=".
   function Key (Line : String) return String is
      Equals : constant Natural := Find (Line, "=", Line'First);
   begin
      return (if Equals = 0 or else Trimmed (Line) (Trimmed (Line)'First) in '#' | '[' then ""
              else Unquoted (Trimmed (Line (Line'First .. Equals - 1))));
   end Key;

   function Value (Line : String) return String is
      Equals : constant Natural := Find (Line, "=", Line'First);
   begin
      return (if Equals = 0 then "" else Trimmed (Line (Equals + 1 .. Line'Last)));
   end Value;

   --  "targets = [...]" for "# targets = [...]", else ""
   function Setting (Line : String) return String is
      T : constant String := Trimmed (Line);
   begin
      return (if Starts (T, "#") then Trimmed (T (T'First + 1 .. T'Last)) else "");
   end Setting;

   function Is_Table (Line : String) return Boolean is (Starts (Trimmed (Line), "["));

   function Is_Dependencies (Line : String) return Boolean is
      T : constant String := Trimmed (Line);
   begin
      return Starts (T, "[[depends-on]]") or else Starts (T, "[depends-on]");
   end Is_Dependencies;

   function Crate_Name (Text : String) return String is
   begin
      for Line of Split (Text, LF) loop
         exit when Is_Table (Line);
         if Key (Line) = "name" then
            declare
               V : constant String := Value (Line);
               Q : constant Natural := (if V'Length < 2 then 0 else Find (V, V (V'First .. V'First), V'First + 1));
            begin
               return (if Q = 0 then "" else V (V'First + 1 .. Q - 1));
            end;
         end if;
      end loop;
      return "";
   end Crate_Name;

   --  The value in the first comment "# <Name> = <value>", or ""
   function Named (Text, Name : String) return String is
   begin
      for Line of Split (Text, LF) loop
         if Key (Setting (Line) & " ") = Name then
            return Value (Setting (Line));
         end if;
      end loop;
      return "";
   end Named;

   function Title (Text : String) return String is
      Crate : constant String := Crate_Name (Text);

      --  The rules are those of Projects.Unit in ada/delivery: at most 48 characters count (Longest there), and "_app"
      --  follows if the name was taken.
      function Fits (S : String) return Boolean is
         Last : Natural := Natural'Min (S'Last, S'First + 47);
      begin
         if S = "" or else S (S'First) not in 'A' .. 'Z' | 'a' .. 'z'
           or else (for some C of S => C not in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_')
           or else Find (S, "__", S'First) > 0 or else S (S'Last) = '_'
         then
            return False;
         end if;
         while S (Last) = '_' loop
            Last := Last - 1;
         end loop;
         return Crate in Lower (S (S'First .. Last)) | Lower (S (S'First .. Last)) & "_app";
      end Fits;

      Written : constant String := Unquoted (Named (Text, "project"));
   begin
      if Fits (Written) then
         return Written;
      end if;
      for Line of Split (Text, LF) loop
         exit when Is_Table (Line);
         if Key (Line) = "description" then
            declare
               V : constant String := Value (Line);
               E : constant Natural := Find (V, ", an Ada", V'First);
            begin
               return (if E > V'First + 1 and then Fits (V (V'First + 1 .. E - 1)) then V (V'First + 1 .. E - 1) else "");
            end;
         end if;
      end loop;
      return "";
   end Title;

   function Without_Title (Text : String) return String is
      Start : constant Natural := Find (Text, "# project = ", Text'First);
   begin
      return (if Start = 0 then Text else Text (Text'First .. Start - 1) & Text (Find (Text & LF, [1 => LF], Start) + 1 .. Text'Last));
   end Without_Title;

   function Targets (Text : String) return String_Vectors.Vector is
      V : constant String := Named (Text, "targets");
   begin
      return (if V = "" then String_Vectors.Empty_Vector else To_Vector (JSON.Files.Parse (V)));
   exception
      when JSON.Format_Error => return String_Vectors.Empty_Vector;
   end Targets;

   function Runtime (Text : String) return String is (Unquoted (Named (Text, "runtime")));

   function Dependencies (Text : String) return String_Vectors.Vector is
      Inside : Boolean := False;
      R      : String_Vectors.Vector;
   begin
      for Line of Split (Text, LF) loop
         if Is_Table (Line) then
            Inside := Is_Dependencies (Line);
         elsif Inside and then Key (Line & " ") /= "" then
            R.Append (Key (Line));
         end if;
      end loop;
      return R;
   end Dependencies;

   function Is_Pins (Line : String) return Boolean is (Starts (Trimmed (Line), "[[pins]]") or else Starts (Trimmed (Line), "[pins]"));

   --  The line that says something about Name in the tables of dependencies or pins, or ""
   function Line_For (Text, Name : String; Pins : Boolean) return String is
      Inside : Boolean := False;
   begin
      for Line of Split (Text, LF) loop
         if Is_Table (Line) then
            Inside := (if Pins then Is_Pins (Line) else Is_Dependencies (Line));
         elsif Inside and then Key (Line & " ") = Name then
            return Without (Line, [1 => CR]);
         end if;
      end loop;
      return "";
   end Line_For;

   --  Two passes over the lines. The first finds the last line of the dependencies and of the pins, behind which
   --  new ones go; the second copies the text, replaces the comments, leaves out what is to be removed and adds
   --  the rest at those places. What has no place yet is added at the end: the tables with their headings, then
   --  the comments. Empty lines at the end of the file are dropped first.
   function Changed
     (Text : String; Targets : String_Vectors.Vector; Runtime : String; Add, Remove : String_Vectors.Vector; Like : String := "") return String
   is
      New_Line        : constant String := (if Find (Text, CR & LF, Text'First) > 0 then CR & LF else [1 => LF]);
      Lines           : String_Vectors.Vector := Split (Text, LF);
      Have            : constant String_Sets.Set := To_Set (Dependencies (Text));
      Missing         : String_Vectors.Vector;              --  the lines to add
      Pins            : String_Vectors.Vector;
      Target_Line     : constant String := "# targets = " & JSON.Files.Image (To_JSON (Targets));
      Runtime_Line    : constant String := "# runtime = """ & Runtime & """";
      Target_Done     : Boolean := False;
      Runtime_Done    : Boolean := False;
      Inside          : Boolean := False;
      Pinned          : Boolean := False;                   --  inside the pins
      Last_Dependency : Natural := 0;                       --  the line after which another one goes
      Last_Pin        : Natural := 0;
      R               : Unbounded_String;
   begin
      for Name of Add loop
         if not Have.Contains (Name) then
            Missing.Append (if Line_For (Like, Name, Pins => False) = "" then Name & " = ""*""" else Line_For (Like, Name, Pins => False));
            if Line_For (Like, Name, Pins => True) /= "" and then Line_For (Text, Name, Pins => True) = "" then
               Pins.Append (Line_For (Like, Name, Pins => True));
            end if;
         end if;
      end loop;
      while not Lines.Is_Empty and then Trimmed (Lines.Last_Element) = "" loop
         Lines.Delete_Last;
      end loop;
      for I in 1 .. Lines.Last_Index loop
         if Is_Table (Lines (I)) then
            Inside := Is_Dependencies (Lines (I));
            Pinned := Is_Pins (Lines (I));
         end if;
         if Is_Table (Lines (I)) or else Key (Lines (I) & " ") /= "" then
            if Inside then
               Last_Dependency := I;
            elsif Pinned then
               Last_Pin := I;
            end if;
         end if;
      end loop;
      Inside := False;
      Pinned := False;
      for I in 1 .. Lines.Last_Index loop
         declare
            Line : constant String := Without (Lines (I), [1 => CR]);
            Name : constant String := Key (Setting (Line) & " ");
         begin
            if Is_Table (Line) then
               Inside := Is_Dependencies (Line);
               Pinned := Is_Pins (Line);
            end if;
            if Name = "targets" then
               Append (R, Target_Line & New_Line);
               Target_Done := True;
            elsif Name = "runtime" then
               Append (R, Runtime_Line & New_Line);
               Runtime_Done := True;

            --  A dependency goes if it is in Remove, a pin only if it also is exactly the one that the IDE writes.
            elsif not ((Inside or else (Pinned and then Trimmed (Line) = Trimmed (Line_For (Like, Key (Line), Pins => True))))
                       and then Key (Line & " ") /= "" and then Remove.Contains (Key (Line)))
            then
               Append (R, Line & New_Line);
            end if;
            if I = Last_Dependency then
               for Line of Missing loop
                  Append (R, Line & New_Line);
               end loop;
            elsif I = Last_Pin then
               for Line of Pins loop
                  Append (R, Line & New_Line);
               end loop;
            end if;
         end;
      end loop;
      if Last_Dependency = 0 and then not Missing.Is_Empty then
         Append (R, New_Line & "[[depends-on]]" & New_Line);
         for Line of Missing loop
            Append (R, Line & New_Line);
         end loop;
      end if;
      if Last_Pin = 0 and then not Pins.Is_Empty then
         Append (R, New_Line & "[[pins]]" & New_Line);
         for Line of Pins loop
            Append (R, Line & New_Line);
         end loop;
      end if;
      if not (Target_Done or else Runtime_Done) then
         Append (R, New_Line & Heading & New_Line);
      end if;
      if not Target_Done then
         Append (R, Target_Line & New_Line);
      end if;
      if not Runtime_Done then
         Append (R, Runtime_Line & New_Line);
      end if;
      return To_String (R);
   end Changed;

end Storage.Manifests;
