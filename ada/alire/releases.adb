--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Origins;
with Texts;    use Texts;
with Versions;

package body Releases is

   use type JSON.Kinds;
   use type JSON.Value;

   function Default_System return JSON.Value is
      R : constant JSON.Value := JSON.New_Object;
   begin
      R.Set ("os", "linux");
      R.Set ("distribution", "ubuntu");
      R.Set ("host-arch", "x86-64");
      R.Set ("word-size", "bits-64");
      R.Set ("toolchain", "system");
      R.Set ("target", "native");
      return R;
   end Default_System;

   function Is_Case (Name : String) return Boolean is (Starts (Name, "case(") and then Ends (Name, ")"));

   --  Properties and their values are compared without regard to case, and "_" counts as "-".
   function Same (S : String) return String is (Replace (Lower (Trim (S)), "_", "-"));

   --  The branch for this system, of a table with a name like "case(os)"; null if there is none. A name in it may stand
   --  for several values: "linux|macos".
   function Branch (Name : String; Choices, System : JSON.Value) return JSON.Value is
      Property : constant String := Same (Name (Name'First + 5 .. Name'Last - 1));
      Here     : constant String := Same (System.Str (Property));
   begin
      if not System.Has (Property) then
         raise Error with "unknown property in " & Name;
      elsif Choices.Kind /= JSON.Object_Kind then
         raise Error with Name & " has no choices";
      end if;
      for I in 1 .. Choices.Length loop
         if (for some C of Split (Choices.Name (I), '|') => Same (C) = Here) then
            return Choices.Item (I);
         end if;
      end loop;
      return Choices.Get ("...");
   end Branch;

   --  What a branch turns into depends on its kind. The members of a table join the table around the case. Any other
   --  value takes the place of that table, as in origin.url."case(os)"; Boolean ones are joined with "and", because
   --  each case of "available" is a condition of its own. In an array, the elements of a branch that is an array join
   --  the others. A table with nothing but a case that has no branch for this system becomes an empty table; as an
   --  element of an array it is left out.
   function Settled (V, System : JSON.Value) return JSON.Value is
   begin
      case V.Kind is
         when JSON.Array_Kind =>
            return R : constant JSON.Value := JSON.New_Array do
               for I in 1 .. V.Length loop
                  declare
                     X : constant JSON.Value := Settled (V.Item (I), System);
                  begin
                     if X.Kind = JSON.Array_Kind and then V.Item (I).Kind = JSON.Object_Kind then
                        for J in 1 .. X.Length loop
                           R.Append (X.Item (J));
                        end loop;
                     elsif not X.Is_Null
                       and then not (X.Kind = JSON.Object_Kind and then X.Length = 0 and then V.Item (I).Length > 0)
                     then
                        R.Append (X);
                     end if;
                  end;
               end loop;
            end return;
         when JSON.Object_Kind =>
            declare
               R       : constant JSON.Value := JSON.New_Object;
               Instead : JSON.Value;             --  a branch that is not a table, as in available or origin
            begin
               for I in 1 .. V.Length loop
                  if Is_Case (V.Name (I)) then
                     declare
                        B : constant JSON.Value := Settled (Branch (V.Name (I), V.Item (I), System), System);
                     begin
                        if B.Kind = JSON.Object_Kind then
                           for J in 1 .. B.Length loop
                              R.Set (B.Name (J), B.Item (J));
                           end loop;
                        elsif B.Kind = JSON.Boolean_Kind and then Instead.Kind = JSON.Boolean_Kind then
                           Instead := +(B.Bool and then Instead.Bool);
                        elsif not B.Is_Null then
                           Instead := B;
                        end if;
                     end;
                  else
                     R.Set (V.Name (I), Settled (V.Item (I), System));
                  end if;
               end loop;
               return (if Instead.Is_Null then R else Instead);
            end;
         when others =>
            return V;
      end case;
   end Settled;

   --  A list, or one table standing for a list of one
   function As_List (V : JSON.Value) return JSON.Value is
   begin
      if V.Kind = JSON.Array_Kind then
         return V;
      end if;
      return R : constant JSON.Value := JSON.New_Array do
         if not V.Is_Null then
            R.Append (V);
         end if;
      end return;
   end As_List;

   --  [{ crate = "^1.0" }, ...] -> [{ name, set }]. Among is the name of the list, for the message.
   function Requirements (V : JSON.Value; Among : String) return JSON.Value is
      L : constant JSON.Value := As_List (V);
   begin
      return R : constant JSON.Value := JSON.New_Array do
         for I in 1 .. L.Length loop
            for J in 1 .. L.Item (I).Length loop
               declare
                  D : constant JSON.Value := JSON.New_Object;
                  S : constant JSON.Value := L.Item (I).Item (J);
               begin
                  if S.Kind /= JSON.String_Kind or else not Versions.Is_Set (S.Str) then
                     raise Error with Among & ": the versions of " & L.Item (I).Name (J) & " cannot be read";
                  end if;
                  D.Set ("name", Lower (L.Item (I).Name (J)));
                  D.Set ("set", S.Str);
                  R.Append (D);
               end;
            end loop;
         end loop;
      end return;
   end Requirements;

   --  A string as it is; the items of an array with ", " between them; "" for anything else
   function Text_Of (V : JSON.Value) return String is
      L : Lists.Vector;
   begin
      if V.Kind = JSON.Array_Kind then
         for I in 1 .. V.Length loop
            L.Append (Text_Of (V.Item (I)));
         end loop;
         return Join (L, ", ");
      end if;
      return (if V.Kind = JSON.String_Kind then V.Str else "");
   end Text_Of;

   --  build-switches: only the version of the language matters here; the board sets the rest. The profile "release"
   --  goes before "*", which stands for all profiles. The value is a list of switches or a name such as "Ada2022".
   function Language (V : JSON.Value) return JSON.Value is
      R : constant JSON.Value := JSON.New_Array;

      procedure Add (From : JSON.Value) is
         A : constant JSON.Value := (if From.Kind = JSON.Object_Kind then From.Get ("ada_version")
           else JSON.Null_Value);
      begin
         if A.Kind = JSON.Array_Kind then
            for I in 1 .. A.Length loop
               R.Append (A.Item (I));
            end loop;
         elsif A.Kind = JSON.String_Kind and then Lower (A.Str) not in "compiler_default" | "no" then
            R.Append (+("-gnat" & Replace (Replace (Lower (A.Str), "ada", ""), "gnat", "")));
         end if;
      end Add;

   begin
      if V.Kind = JSON.Object_Kind then
         Add (V.Get (if V.Get ("release").Kind = JSON.Object_Kind
           and then V.Get ("release").Has ("ada_version") then "release" else "*"));
      end if;
      return R;
   end Language;

   --  The table "configuration" with the defaults of Alire filled in, also if there is no such table
   function Configuration (V : JSON.Value) return JSON.Value is
      R : constant JSON.Value := JSON.New_Object;
   begin
      R.Set ("disabled", V.Kind = JSON.Object_Kind and then V.Bool ("disabled"));
      R.Set ("ada", V.Kind /= JSON.Object_Kind or else V.Bool ("generate_ada", True));
      R.Set ("gpr", V.Kind /= JSON.Object_Kind or else V.Bool ("generate_gpr", True));
      R.Set ("dir", (if V.Kind = JSON.Object_Kind then V.Str ("output_dir", "config") else "config"));
      R.Set ("variables", (if V.Kind = JSON.Object_Kind and then V.Has ("variables") then V.Get ("variables")
        else JSON.New_Object));
      R.Set ("values", (if V.Kind = JSON.Object_Kind and then V.Has ("values") then V.Get ("values")
        else JSON.New_Object));
      return R;
   end Configuration;

   --  An action that writes or changes sources before they are compiled: its type, or ""
   function Action (V : JSON.Value) return String is
      L : constant JSON.Value := As_List (V);
   begin
      for I in 1 .. L.Length loop
         if L.Item (I).Kind = JSON.Object_Kind and then L.Item (I).Get ("type").Kind = JSON.String_Kind
           and then L.Item (I).Str ("type") in "post-fetch" | "pre-build"
         then
            return L.Item (I).Str ("type");
         end if;
      end loop;
      return "";
   end Action;

   function Read (Manifest, System : JSON.Value) return JSON.Value is
      M : constant JSON.Value := Settled (Manifest, System);
      R : constant JSON.Value := JSON.New_Object;
   begin
      if M.Get ("name").Kind /= JSON.String_Kind then
         raise Error with "the manifest has no name";
      end if;
      R.Set ("name", Lower (M.Str ("name")));
      if M.Has ("version") and then not Versions.Is_Version (M.Str ("version")) then
         raise Error with """" & M.Str ("version") & """ is not a version";
      end if;
      R.Set ("version", (if M.Has ("version") then Versions.Whole (M.Str ("version")) else ""));
      R.Set ("description", Text_Of (M.Get ("description")));
      R.Set ("licenses", Text_Of (M.Get ("licenses")));
      R.Set ("website", Text_Of (M.Get ("website")));
      R.Set ("depends", Requirements (M.Get ("depends-on"), "depends-on"));
      R.Set ("forbids", Requirements (M.Get ("forbids"), "forbids"));
      declare
         P : constant JSON.Value := As_List (M.Get ("provides"));
         Q : constant JSON.Value := JSON.New_Array;
      begin
         for I in 1 .. P.Length loop
            declare
               L : constant Lists.Vector := Split (Text_Of (P.Item (I)), '=');
               O : constant JSON.Value := JSON.New_Object;
            begin
               if L.Last_Index = 2 then
                  O.Set ("name", Lower (Trim (L (1))));
                  O.Set ("version", Trim (L (2)));
                  Q.Append (O);
               end if;
            end;
         end loop;
         R.Set ("provides", Q);
      end;
      R.Set ("available", (if M.Get ("available").Kind = JSON.Boolean_Kind then M.Bool ("available") else True));
      R.Set ("system", not Manifest.Has ("origin"));
      R.Set ("origin", Origins.Locate (M.Get ("origin")));
      R.Set ("externals", (if M.Get ("gpr-set-externals").Kind = JSON.Object_Kind then M.Get ("gpr-set-externals")
        else JSON.New_Object));
      declare
         P : constant JSON.Value := As_List (M.Get ("project-files"));
      begin
         if P.Length = 0 then
            P.Append (+(Lower (M.Str ("name")) & ".gpr"));
         end if;
         R.Set ("projects", P);
      end;
      R.Set ("config", Configuration (M.Get ("configuration")));
      R.Set ("action", Action (M.Get ("actions")));
      R.Set ("ada_version", Language (M.Get ("build-switches")));
      return R;
   end Read;

end Releases;
