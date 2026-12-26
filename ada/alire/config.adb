--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Latin_1; use Ada.Characters.Latin_1;
with Ada.Strings.Unbounded;  use Ada.Strings.Unbounded;
with Texts;                  use Texts;

package body Config is

   use type JSON.Kinds;
   use type JSON.Number;

   function Quoted (S : String) return String is ("""" & Replace (S, """", """""") & """");

   --  A number as Ada text, always with all its digits; JSON writes 1e+20 for large ones. From 9.0e15 on, a Long_Float
   --  may already be another number than the one in the manifest.
   function Whole (V : JSON.Value) return String is
     (if V.Kind /= JSON.Number_Kind or else V.Num /= JSON.Number'Truncation (V.Num) then
         raise Error with "expected a whole number"
      elsif abs V.Num >= 9.0e15 then raise Error with "one of its settings has a number too large to be kept exactly"
      else Trim (Long_Long_Integer'Image (Long_Long_Integer (V.Num))));
   function Real (V : JSON.Value) return String is
     (if V.Kind = JSON.Number_Kind then Trim (Long_Float'Image (Long_Float (V.Num))) else raise Error
       with "expected a number");

   type Forms is (As_Ada, As_Project);

   --  The declarations, which are the same in both files but for their syntax
   function Body_Text (Form : Forms; Release, Values, System : JSON.Value) return String is
      R : Unbounded_String;
      C : constant JSON.Value := Release.Get ("config");
      V : constant JSON.Value := C.Get ("variables");

      procedure Put (S : String) is
      begin
         Append (R, "   " & S & LF);
      end Put;

      --  Declarations of a string, a number and an enumeration with its type. Value is not quoted yet.
      procedure Text (Name, Value : String) is
      begin
         Put (Name & (if Form = As_Ada then " : constant String := " else " := ") & Quoted (Value) & ";");
      end Text;
      procedure Number (Name, Value : String) is
      begin
         Put (Name & (if Form = As_Ada then " : constant := " & Value else " := " & Quoted (Value)) & ";");
      end Number;
      procedure Choice (Name, Value : String; From : JSON.Value) is
         L : Lists.Vector;
      begin
         for I in 1 .. From.Length loop
            L.Append (if Form = As_Ada then From.Item (I).Str else Quoted (From.Item (I).Str));
         end loop;
         if not (for some I in 1 .. From.Length => From.Item (I).Str = Value) then
            raise Error with Name & " cannot be " & Value;
         end if;
         Put ("type " & Name & "_Kind is (" & Join (L, ", ") & ");");
         Put (Name & " : " & (if Form = As_Ada then "constant " else "") & Name & "_Kind := "
              & (if Form = As_Ada then Value else Quoted (Value)) & ";");
      end Choice;

      Profiles : constant JSON.Value := JSON.Parse ("[""release"", ""validation"", ""development""]");

      --  What another crate set for this name; null if none did
      function Given (Name : String) return JSON.Value is
      begin
         for I in 1 .. Values.Length loop
            if Lower (Values.Name (I)) = Lower (Name) then
               return Values.Item (I);
            end if;
         end loop;
         return JSON.Null_Value;
      end Given;

   begin
      Text ("Crate_Version", Release.Str ("version"));
      Text ("Crate_Name", Release.Str ("name"));
      Text ("Alire_Host_OS", System.Str ("os"));
      Text ("Alire_Host_Arch", Replace (System.Str ("host-arch"), "-", "_"));
      Text ("Alire_Host_Distro", System.Str ("distribution"));
      Choice ("Build_Profile", "release", Profiles);
      for I in 1 .. V.Length loop
         declare
            Name : constant String := V.Name (I);
            D    : constant JSON.Value := V.Item (I);
            Kind : constant String := Lower (D.Str ("type"));
            X    : constant JSON.Value := (if Given (Name).Is_Null then D.Get ("default") else Given (Name));
            procedure Bounds (Low, High : String) is
            begin
               if Low /= "" then
                  Number (Name & "_First", Low);
               end if;
               if High /= "" then
                  Number (Name & "_Last", High);
               end if;
            end Bounds;
         begin
            if X.Is_Null then
               raise Error with "its setting " & Name & " has no value";
            elsif Kind = "string" then
               Text (Name, X.Str);
            elsif Kind = "boolean" then
               if Form = As_Ada then
                  Put (Name & " : constant Boolean := " & (if X.Bool then "True" else "False") & ";");
               else
                  Text (Name, (if X.Bool then "True" else "False"));
               end if;
            elsif Kind = "enum" then
               Choice (Name, X.Str, D.Get ("values"));
            elsif Kind = "integer" then
               Bounds ((if D.Has ("first") then Whole (D.Get ("first")) else "-9223372036854775808"),
                       (if D.Has ("last") then Whole (D.Get ("last")) else "9223372036854775807"));
               Number (Name, Whole (X));
            elsif Kind = "real" then
               --  alr writes -inf and +inf for bounds that are not given, which is not Ada
               Bounds ((if D.Get ("first").Kind = JSON.Number_Kind then Real (D.Get ("first")) else ""),
                       (if D.Get ("last").Kind = JSON.Number_Kind then Real (D.Get ("last")) else ""));
               Number (Name, Real (X));
            else
               raise Error with "its setting " & Name & " has the unknown type " & D.Str ("type");
            end if;
         end;
      end loop;
      return To_String (R);
   exception
      when JSON.Format_Error => raise Error with "one of its settings has a value of the wrong type";
   end Body_Text;

   function Ada_Package (Release, Values, System : JSON.Value) return String is
      Name : constant String := Mixed (Release.Str ("name")) & "_Config";
   begin
      return "--  Configuration for " & Release.Str ("name") & ", as Alire generates it" & LF
        & "pragma Restrictions (No_Elaboration_Code);" & LF & "pragma Style_Checks (Off);" & LF & LF
        & "package " & Name & " is" & LF & "   pragma Pure;" & LF & LF
        & Body_Text (As_Ada, Release, Values, System) & LF & "end " & Name & ";" & LF;
   end Ada_Package;

   function Project (Release, Values, System : JSON.Value) return String is
      Name  : constant String := Mixed (Release.Str ("name")) & "_Config";
      A     : constant JSON.Value := Release.Get ("ada_version");
      Flags : Lists.Vector;
   begin
      Flags.Append (Quoted ("-gnatW8"));
      for I in 1 .. A.Length loop
         Flags.Append (Quoted (A.Item (I).Str));
      end loop;
      return "abstract project " & Name & " is" & LF
        & Body_Text (As_Project, Release, Values, System)
        & "   Ada_Compiler_Switches := (" & Join (Flags, ", ") & ");" & LF & "end " & Name & ";" & LF;
   end Project;

end Config;
