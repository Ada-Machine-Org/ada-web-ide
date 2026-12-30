--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Exceptions;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Config;
with Long_Texts;
with Projects;
with Texts;                 use Texts;

--  Plan goes through these steps:
--    1. Load reads the project files of the crate, each after those it names, until all texts are there.
--    2. Use_Project goes through the files of the repository for each project and takes those that are its sources,
--       under the name that GNAT expects without a project file.
--    3. The generated package is added.
--  A reason to refuse the crate is raised as Refused wherever it is found; Plan turns it into the answer.
package body Sources is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use type JSON.Kinds;
   use type JSON.Value;

   Refused : exception;                         --  with the reason
   Outside : exception;                         --  a path that leaves the repository

   package Places is new Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   --  The folder of a path, without "/" at the end; "" at the top. Base is the rest.
   function Directory (Path : String) return String is
   begin
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            return Path (Path'First .. I - 1);
         end if;
      end loop;
      return "";
   end Directory;
   function Base (Path : String) return String is
     (if Directory (Path) = "" then Path else Path (Path'First + Directory (Path)'Length + 1 .. Path'Last));

   --  Base/Relative without "." and "..". What starts with a project's Project_Dir does not depend on Base.
   --  Raises Outside if it leaves the repository or is any other absolute path.
   function Joined (Base, Relative : String) return String is
      L : Lists.Vector := Split (Base, '/');
   begin
      if Starts (Relative, Projects.Root) then
         return Joined ("", "./" & Relative (Relative'First + Projects.Root'Length .. Relative'Last));
      elsif Starts (Relative, "/") or else Contains (Relative, ":") then
         raise Outside;
      end if;
      for P of Split (Replace (Relative, "\", "/"), '/') loop
         if P = ".." then
            if L.Is_Empty then
               raise Outside;
            end if;
            L.Delete_Last;
         elsif P /= "." then
            L.Append (P);
         end if;
      end loop;
      return Join (L, "/");
   end Joined;

   --  GNAT's convention. Children of A, G, I and S get a tilde, because a-, g-, i- and s- are the runtime's.
   function Standard_File (Unit : String; Spec : Boolean) return String is
      N : String := Replace (Lower (Unit), ".", "-");
   begin
      if N'Length > 2 and then N (N'First + 1) = '-' and then N (N'First) in 'a' | 'g' | 'i' | 's' then
         N (N'First + 1) := '~';
      end if;
      return N & (if Spec then ".ads" else ".adb");
   end Standard_File;

   --  A name of a unit in lower case, with any of the characters that may separate its parts
   function Is_Unit (S : String) return Boolean is
     (S /= "" and then S (S'First) in 'a' .. 'z' and then S (S'Last) not in '-' | '~' | '.' | '_'
      and then (for all I in S'Range =>
                  (if S (I) in '-' | '~' | '.' then S (I + 1) in 'a' .. 'z'
                    else S (I) in 'a' .. 'z' | '0' .. '9' | '_')));

   function Plan (Release, Releases, System, Tree, Files, Taken : JSON.Value) return JSON.Value is

      Name      : constant String := Release.Str ("name");
      Origin    : constant JSON.Value := Release.Get ("origin");
      Settings  : constant JSON.Value := Release.Get ("config");
      Externals : constant JSON.Value := JSON.New_Object;
      Values    : constant JSON.Value := JSON.New_Object;       --  what other crates set in <crate>_config
      Known     : constant JSON.Value := JSON.New_Object;
      Need      : constant JSON.Value := JSON.New_Array;
      Blobs     : Places.Map;                                   --  path of a file -> its place in Tree
      Modules   : Lists.Vector;                                 --  folders whose contents are in another repository
      Visited   : Texts.Sets.Set;

      --  Project files of this crate, those used by others first
      Own       : Lists.Vector;
      Own_Names : Lists.Vector;                                 --  names of these projects, in the same order

      Found    : Places.Map;                                    --  standard file name -> place in Listed
      Listed   : constant JSON.Value := JSON.New_Array;
      Switches : constant JSON.Value := JSON.New_Array;
      Notes    : constant JSON.Value := JSON.New_Array;
      Bytes    : Natural := 0;

      --  External values and settings that any crate of the solution gives; where several do, the last one counts.
      procedure Collect_Settings is
      begin
         Externals.Set ("ALIRE", "True");
         for I in 1 .. Releases.Length loop
            declare
               X : constant JSON.Value := Releases.Item (I).Get ("externals");
               V : constant JSON.Value := Releases.Item (I).Get ("config").Get ("values").Get (Name);
            begin
               for J in 1 .. X.Length loop
                  if X.Item (J).Kind = JSON.String_Kind then
                     Externals.Set (X.Name (J), X.Item (J));
                  end if;
               end loop;
               if V.Kind = JSON.Object_Kind then
                  for J in 1 .. V.Length loop
                     Values.Set (V.Name (J), V.Item (J));
                  end loop;
               end if;
            end;
         end loop;
      end Collect_Settings;

      --  Reads a project file after those it names. Without its text, notes that it is needed.
      --  A file in a with clause is looked for next to the project file, then in the crate's top folder. A project is
      --  only evaluated while nothing is needed: its values may depend on the missing ones.
      procedure Load (Path : String) is
      begin
         if Visited.Contains (Path) then
            return;
         end if;
         Visited.Insert (Path);
         if not Files.Has (Path) then
            Need.Append (+Path);
            return;
         end if;
         for W of Projects.Withs (Files.Str (Path)) loop
            declare
               File : constant String := Long_Texts.Choice (Ends (Lower (W), ".gpr"), W, W & ".gpr");
               Near : Unbounded_String;
            begin
               begin
                  Near := To_Unbounded_String (Joined (Directory (Path), File));
               exception
                  when Outside => null;
               end;
               if Lower (Base (File)) = Name & "_config.gpr" then
                  if not Known.Has (Name & "_config") and then not Settings.Bool ("disabled") then
                     Known.Set (Name & "_config", Projects.Read (Config.Project (Release, Values, System),
                       Directory (To_String (Near)), Known, Externals));
                  end if;
               elsif Blobs.Contains (To_String (Near)) then
                  Load (To_String (Near));
               elsif Blobs.Contains (Joined (Origin.Str ("dir"), Base (File))) then
                  Load (Joined (Origin.Str ("dir"), Base (File)));
               end if;                                          --  else another crate's: what it says stays unknown
            end;
         end loop;
         if Need.Length = 0 then
            declare
               P : constant JSON.Value := Projects.Read (Files.Str (Path), Directory (Path), Known, Externals);
            begin
               Own.Append (Path);
               Own_Names.Append (P.Str ("name"));
            end;
         end if;
      exception
         when E : Projects.Error => raise Refused with "its project file " & Base (Path) & " cannot be read: "
           & Ada.Exceptions.Exception_Message (E);
      end Load;

      --  Takes the sources, exceptions and switches of one project. Path is its file, P the project from package
      --  Projects.
      procedure Use_Project (Path : String; P : JSON.Value) is
         A : constant JSON.Value := P.Get ("attributes");
         N : constant JSON.Value := P.Get ("packages").Get ("naming");
         C : constant JSON.Value := P.Get ("packages").Get ("compiler");
         procedure Unknown (What : String) with No_Return;
         procedure Unknown (What : String) is
         begin
            raise Refused with "its project file " & Base (Path) & " takes " & What
              & " from a setting that is not known here";
         end Unknown;

         function Lower_List (Attribute : String) return Texts.Sets.Set is
            V : constant JSON.Value := A.Get (Attribute);
         begin
            return S : Texts.Sets.Set do
               if V.Kind = JSON.Array_Kind then
                  for I in 1 .. V.Length loop
                     S.Include (Lower (V.Item (I).Str));
                  end loop;
               elsif A.Has (Attribute) then
                  Unknown (Attribute);
               end if;
            end return;
         end Lower_List;

         Only      : constant Texts.Sets.Set := Lower_List ("source_files");
         Without_1 : constant Texts.Sets.Set := Lower_List ("excluded_source_files");
         Without_2 : constant Texts.Sets.Set := Lower_List ("locally_removed_files");
         Languages : constant Texts.Sets.Set := Lower_List ("languages");

         --  Folders with sources: Direct as they are, Deep with all below them (written "src/**"), Parents only what is
         --  one level below them ("src/*"). Those whose names begin with No_ are excluded in the same three ways, and
         --  that counts more. Each starts with "/", so that the top is "/".
         Direct, Deep, Parents, No_Direct, No_Deep, No_Parents : Lists.Vector;

         --  Adds the folders that Attribute names: Flat is Direct or No_Direct, Below is one for Deep, Above one for
         --  Parents.
         procedure Folders (Attribute : String; Flat, Below, Above : in out Lists.Vector) is
            V : constant JSON.Value := A.Get (Attribute);
         begin
            for I in 1 .. V.Length loop
               declare
                  S : constant String := V.Item (I).Str;
                  D : constant String := Long_Texts.Choice (S = "", ".", S);
               begin
                  if Ends (D, "**") then
                     Below.Append ("/" & Joined (Directory (Path), D (D'First .. D'Last - 2)));
                  elsif Ends (D, "/*") then
                     Above.Append ("/" & Joined (Directory (Path), D (D'First .. D'Last - 1)));
                  elsif Contains (D, "*") then
                     raise Refused with "its project file " & Base (Path) & " chooses folders by the pattern " & D;
                  else
                     Flat.Append ("/" & Joined (Directory (Path), D));
                  end if;
               end;
            end loop;
         exception
            when Outside => raise Refused with "its project file " & Base (Path) & " uses folders outside the crate";
         end Folders;

         function Has_Folder (Folder : String; Flat, Below, Above : Lists.Vector) return Boolean is
           ((for some F of Flat => F = "/" & Folder)
            or else (for some B of Below => B = "/" or else B = "/" & Folder or else Starts ("/" & Folder, B & "/"))
            or else (Folder /= "" and then Above.Contains ("/" & Directory (Folder))));

         --  An attribute of package Naming
         function Naming (Attribute, Default : String) return String is
            Attributes : constant JSON.Value := N.Get ("attributes");
         begin
            if N.Is_Null or else not Attributes.Has (Attribute) then
               return Default;
            elsif Attributes.Get (Attribute).Kind /= JSON.String_Kind then
               Unknown ("the names of its files");
            end if;
            return Attributes.Str (Attribute);
         end Naming;

         Exceptions, Replaced : Maps.Map;       --  file -> standard name; standard names that have an exception

         --  for Spec ("Unit") use "file", for Body (...), and their older names. The name of the attribute contains
         --  the unit: spec(unit).
         procedure Add_Exceptions is
            Attributes : constant JSON.Value := N.Get ("attributes");
         begin
            for I in 1 .. Attributes.Length loop
               declare
                  K    : constant String := Attributes.Name (I);
                  Spec : constant Boolean := Starts (K, "spec(") or else Starts (K, "specification(");
               begin
                  if Attributes.Item (I).Is_Null then
                     raise Refused with "its project file " & Base (Path)
                       & " names files in a way that cannot be followed here";
                  elsif Spec or else Starts (K, "body(") or else Starts (K, "implementation(") then
                     declare
                        Unit : String renames K ((if Spec then (if Starts (K, "spec(") then 6 else 15)
                          elsif Starts (K, "body(") then 6 else 16) .. K'Last - 1);
                     begin
                        Exceptions.Include (Attributes.Str (K), Standard_File (Unit, Spec));
                        Replaced.Include (Standard_File (Unit, Spec), "");
                     end;
                  end if;
               end;
            end loop;
         end Add_Exceptions;

         --  Adds the file at Path under the name File. The same contents twice in this crate are no conflict.
         procedure Take (Path, File : String; Blob : JSON.Value) is
         begin
            if Settings.Bool ("ada") and then not Settings.Bool ("disabled") and then File = Name & "_config.ads" then
               return;                                          --  generated anew
            elsif Taken.Has (File) then
               raise Refused with "crate " & Taken.Str (File) & " has a file with the same name, " & File;
            elsif Found.Contains (File) then
               if Listed.Item (Found (File)).Str ("sha") = Blob.Str ("sha") then
                  return;
               end if;
               raise Refused with "it has two files for one unit: " & Listed.Item (Found (File)).Str ("path")
                 & " and " & Path;
            end if;
            declare
               F : constant JSON.Value := JSON.New_Object;
            begin
               F.Set ("path", Path);
               F.Set ("file", File);
               F.Set ("sha", Blob.Get ("sha"));
               F.Set ("size", Blob.Get ("size"));
               Listed.Append (F);
               Found.Insert (File, Listed.Length);
               Bytes := Bytes + Blob.Int ("size");
               if Listed.Length > Max_Files or else Bytes > Max_Bytes then
                  raise Refused with "it is too large for the browser";
               end if;
            end;
         end Take;

         --  Only switches that change what the sources mean. Optimisation, checks and warnings are the board's.
         procedure Add_Switches is
            Attributes : constant JSON.Value := C.Get ("attributes");
            procedure Add (V : JSON.Value) is
            begin
               for I in 1 .. V.Length loop
                  declare
                     S : constant String := V.Item (I).Str;
                  begin
                     if Starts (S, "-gnatep") then
                        raise Refused with "its sources have to go through a preprocessor first";
                     elsif S in "-gnat83" | "-gnat95" | "-gnat05" | "-gnat12"
                       | "-gnat2005" | "-gnat2012" | "-gnat2022"
                       | "-gnat20" | "-gnat22" | "-gnatX" | "-gnatX0"
                       or else Starts (S, "-gnatW") or else Starts (S, "-gnateD")
                     then
                        if not (for some J in 1 .. Switches.Length => Switches.Item (J).Str = S) then
                           Switches.Append (+S);
                        end if;
                     end if;
                  end;
               end loop;
            end Add;
         begin
            if C.Is_Null then
               return;
            end if;
            for K of Lists.Vector'["default_switches(ada)", "switches(ada)"] loop
               if Attributes.Get (K).Kind = JSON.Array_Kind then
                  Add (Attributes.Get (K));
               end if;
            end loop;
            if Attributes.Has ("local_configuration_pragmas") then
               Notes.Append (+"Its file with configuration pragmas is not used.");
            end if;
         end Add_Switches;

         Spec_Suffix, Body_Suffix, Separate_Suffix, Dot, Casing : Unbounded_String;

      begin
         if Starts (P.Str ("kind"), "aggregate") then
            raise Refused with "its project file " & Base (Path) & " combines several projects";
         elsif P.Str ("extends") /= "" then
            raise Refused with "its project file " & Base (Path) & " extends another project";
         elsif P.Has ("unknown_case") or else N.Has ("unknown_case") then
            raise Refused with "its project file " & Base (Path) & " depends in line"
              & Integer'Image (if P.Has ("unknown_case") then P.Int ("unknown_case") else N.Int ("unknown_case"))
              & " on a setting that is not known here";
         elsif A.Get ("externally_built").Kind = JSON.String_Kind
           and then Lower (A.Str ("externally_built")) = "true" then
            raise Refused with "it only describes a library that is already compiled";
         elsif A.Has ("source_list_file") or else A.Has ("excluded_source_list_file") then
            raise Refused with "its project file " & Base (Path) & " keeps the list of its sources in another file";
         elsif A.Has ("source_dirs") and then A.Get ("source_dirs").Kind /= JSON.Array_Kind then
            Unknown ("its folders");
         end if;
         if A.Has ("source_dirs") then
            Folders ("source_dirs", Direct, Deep, Parents);
         else
            Direct.Append ("/" & Directory (Path));
         end if;
         if A.Get ("excluded_source_dirs").Kind = JSON.Array_Kind then
            Folders ("excluded_source_dirs", No_Direct, No_Deep, No_Parents);
         elsif A.Has ("excluded_source_dirs") then
            Unknown ("the folders it leaves out");
         end if;
         for M of Modules loop
            for L of Lists.Vector'(Lists."&" (Direct, Lists."&" (Deep, Parents))) loop
               if L = "/" & M or else Starts (L, "/" & M & "/") then
                  raise Refused with "a part of it, the folder " & M & ", is in another repository (a git submodule)";
               end if;
            end loop;
         end loop;
         if not N.Is_Null then
            Add_Exceptions;
         end if;
         Spec_Suffix := To_Unbounded_String (Naming ("spec_suffix(ada)", Naming ("specification_suffix(ada)", ".ads")));
         Body_Suffix := To_Unbounded_String (Naming ("body_suffix(ada)",
           Naming ("implementation_suffix(ada)", ".adb")));
         Separate_Suffix := To_Unbounded_String (Naming ("separate_suffix", To_String (Body_Suffix)));
         Dot := To_Unbounded_String (Naming ("dot_replacement", "-"));
         Casing := To_Unbounded_String (Lower (Naming ("casing", "lowercase")));

         for B in Blobs.Iterate loop
            declare
               Full   : constant String := Places.Key (B);
               Folder : constant String := Directory (Full);
               File   : constant String := Base (Full);
               Blob   : constant JSON.Value := Tree.Item (Places.Element (B));

               function Has_Suffix (S : Unbounded_String) return Boolean is
                 (Length (S) > 0 and then Ends (File, To_String (S)) and then File'Length > Length (S));

               --  A file named after its unit. Not taken if the project gives the unit another file.
               procedure By_Name (Suffix : Unbounded_String; Spec : Boolean) is
                  Plain : String renames File (File'First .. File'Last - Length (Suffix));
                  Unit  : constant String := Lower (if Dot = "-" then Plain else Replace (Plain, To_String (Dot), "."));
                  Std   : constant String := (if Dot = "-" then Lower (Plain) & (if Spec then ".ads" else ".adb")
                    else Standard_File (Unit, Spec));
               begin
                  if not Is_Unit (Unit) or else (Casing = "lowercase" and then Plain /= Lower (Plain)) then
                     return;                                    --  GNAT would not see it either
                  elsif not Replaced.Contains (Std) then
                     Take (Full, Std, Blob);
                  end if;
               end By_Name;
            begin
               if Has_Folder (Folder, Direct, Deep, Parents)
                 and then not Has_Folder (Folder, No_Direct, No_Deep, No_Parents)
                 and then (not A.Has ("source_files") or else Only.Contains (Lower (File)))
                 and then not Without_1.Contains (Lower (File)) and then not Without_2.Contains (Lower (File))
               then
                  if Exceptions.Contains (File) then
                     Take (Full, Exceptions (File), Blob);
                  elsif Has_Suffix (Spec_Suffix) then
                     By_Name (Spec_Suffix, Spec => True);
                  elsif Has_Suffix (Body_Suffix) then
                     By_Name (Body_Suffix, Spec => False);
                  elsif Has_Suffix (Separate_Suffix) then
                     By_Name (Separate_Suffix, Spec => False);
                  elsif (for some L of Languages => L /= "ada")
                    and then (for some E of Lists.Vector'[".c", ".cc", ".cpp", ".cxx", ".s", ".asm"] =>
                      Ends (Lower (File), E))
                  then
                     raise Refused with "it has parts in C or assembler (" & File
                       & "), and the browser only has an Ada compiler";
                  end if;
               end if;
            end;
         end loop;
         Add_Switches;
      end Use_Project;

      Answer : constant JSON.Value := JSON.New_Object;

   begin
      if Origin.Has ("refuse") then
         raise Refused with Origin.Str ("refuse");
      elsif Release.Str ("action") /= "" then
         raise Refused with "it runs a script of its own before it can be compiled (" & Release.Str ("action") & ")";
      end if;
      Collect_Settings;
      for I in 1 .. Tree.Length loop
         if Tree.Item (I).Str ("type") = "blob" then
            Blobs.Include (Tree.Item (I).Str ("path"), I);
         elsif Tree.Item (I).Str ("type") = "commit" then
            Modules.Append (Tree.Item (I).Str ("path"));
         end if;
      end loop;
      for I in 1 .. Release.Get ("projects").Length loop
         declare
            P : constant String := Joined (Origin.Str ("dir"), Release.Get ("projects").Item (I).Str);
         begin
            if not Blobs.Contains (P) then
               raise Refused with "its project file " & P & " is missing";
            end if;
            Load (P);
         end;
      end loop;
      if Need.Length > 0 then
         Answer.Set ("need", Need);
         return Answer;
      end if;
      declare
         function Is_Program (P : JSON.Value) return Boolean is (P.Get ("attributes").Get ("main").Length > 0);
         Libraries : constant Boolean := (for some N of Own_Names => not Is_Program (Known.Get (N)));
      begin
         for I in 1 .. Own.Last_Index loop
            --  Next to a library, a program is its example or test
            if not Libraries or else not Is_Program (Known.Get (Own_Names (I))) then
               Use_Project (Own (I), Known.Get (Own_Names (I)));
            end if;
         end loop;
      end;
      if not (for some I in 1 .. Listed.Length => Ends (Listed.Item (I).Str ("file"), ".ads")) then
         raise Refused with "no Ada packages were found where its project file says";
      end if;
      Answer.Set ("files", Listed);
      Answer.Set ("switches", Switches);
      Answer.Set ("notes", Notes);
      Answer.Set ("max_bytes", Max_Bytes);
      declare
         G : constant JSON.Value := JSON.New_Object;
      begin
         if Settings.Bool ("ada") and then not Settings.Bool ("disabled") then
            G.Set (Name & "_config.ads", Config.Ada_Package (Release, Values, System));
         end if;
         Answer.Set ("generated", G);
      end;
      return Answer;
   exception
      when E : Refused | Config.Error =>
         return R : constant JSON.Value := JSON.New_Object do
            R.Set ("refuse", Ada.Exceptions.Exception_Message (E));
         end return;
      when Outside =>
         return R : constant JSON.Value := JSON.New_Object do
            R.Set ("refuse", "its project file uses files outside the crate");
         end return;
   end Plan;

end Sources;
