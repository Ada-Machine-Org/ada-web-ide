--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with JSON;

package body Storage.Manifests is

   Heading : constant String := "# Read by the IDE only";

   function Unquoted (S : String) return String is
     (if S'Length >= 2 and then S (S'First) in '"' | ''' and then S (S'Last) = S (S'First) then S (S'First + 1 .. S'Last - 1) else S);

   --  The two sides of "key = value"; both "" if the line is something else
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

   function Named (Text, Name : String) return String is
   begin
      for Line of Split (Text, LF) loop
         if Key (Setting (Line) & " ") = Name then
            return Value (Setting (Line));
         end if;
      end loop;
      return "";
   end Named;

   function Targets (Text : String) return String_Vectors.Vector is
      V : constant String := Named (Text, "targets");
   begin
      return (if V = "" then String_Vectors.Empty_Vector else To_Vector (JSON.Parse (V)));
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

   function Changed
     (Text : String; Targets : String_Vectors.Vector; Runtime : String; Add, Remove : String_Vectors.Vector) return String
   is
      New_Line        : constant String := (if Find (Text, CR & LF, Text'First) > 0 then CR & LF else [1 => LF]);
      Lines           : String_Vectors.Vector := Split (Text, LF);
      Have            : constant String_Sets.Set := To_Set (Dependencies (Text));
      Missing         : String_Vectors.Vector;
      Target_Line     : constant String := "# targets = " & JSON.Image (To_JSON (Targets));
      Runtime_Line    : constant String := "# runtime = """ & Runtime & """";
      Target_Done     : Boolean := False;
      Runtime_Done    : Boolean := False;
      Inside          : Boolean := False;
      Last_Dependency : Natural := 0;                       --  the line after which another one goes
      R               : Unbounded_String;
   begin
      for Name of Add loop
         if not Have.Contains (Name) then
            Missing.Append (Name);
         end if;
      end loop;
      while not Lines.Is_Empty and then Trimmed (Lines.Last_Element) = "" loop
         Lines.Delete_Last;
      end loop;
      for I in 1 .. Lines.Last_Index loop
         if Is_Table (Lines (I)) then
            Inside := Is_Dependencies (Lines (I));
            if Inside then
               Last_Dependency := I;
            end if;
         elsif Inside and then Key (Lines (I) & " ") /= "" then
            Last_Dependency := I;
         end if;
      end loop;
      Inside := False;
      for I in 1 .. Lines.Last_Index loop
         declare
            Line : constant String := Without (Lines (I), [1 => CR]);
            Name : constant String := Key (Setting (Line) & " ");
         begin
            if Is_Table (Line) then
               Inside := Is_Dependencies (Line);
            end if;
            if Name = "targets" then
               Append (R, Target_Line & New_Line);
               Target_Done := True;
            elsif Name = "runtime" then
               Append (R, Runtime_Line & New_Line);
               Runtime_Done := True;
            elsif not (Inside and then Key (Line & " ") /= "" and then Remove.Contains (Key (Line))) then
               Append (R, Line & New_Line);
            end if;
            if I = Last_Dependency then
               for Name of Missing loop
                  Append (R, Name & " = ""*""" & New_Line);
               end loop;
            end if;
         end;
      end loop;
      if Last_Dependency = 0 and then not Missing.Is_Empty then
         Append (R, New_Line & "[[depends-on]]" & New_Line);
         for Name of Missing loop
            Append (R, Name & " = ""*""" & New_Line);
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
