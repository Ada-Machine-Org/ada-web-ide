--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Long_Texts;
with Storage.Manifests;
with Storage.Strings; use Storage.Strings;

package body Storage.Layout is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   Manifest : constant String := "alire.toml";
   Script   : constant String := "ada-machine.sh";          --  see ada/delivery: every project made here has it
   Ignored  : constant String := ".gitignore";

   function Is_Ada (Path : String) return Boolean is (Ends (Lower (Path), ".ads") or else Ends (Lower (Path), ".adb"));

   function Inside (Path, Root : String) return Boolean is (Root = "" or else Starts (Path, Root & "/"));

   --  Path counted from Root. It has to be Inside.
   function Relative (Path, Root : String) return String is
     (if Root = "" then Path else Path (Path'First + Root'Length + 1 .. Path'Last));

   --  The document in this file. Board is the target of a variant, else "".
   --  File names follow GNAT: "-" stands for the dot, "~" too after a single letter that the runtime uses.
   function Doc_Of (File, Board : String) return String is
      Name : String := Lower (File (File'First .. File'Last - 4));
   begin
      for C of Name loop
         if C in '-' | '~' then
            C := '.';
         end if;
      end loop;
      return Name & (if Board = "" then "" else "@" & Board) & (if Ends (Lower (File), "s") then "#spec" else "#body");
   end Doc_Of;

   --  The other way round. GNAT takes "~" where the first part is a, g, i or s, because a-, g-, i- and s- begin
   --  the files of its own runtime.
   function File_Of (Doc : String) return String is
      Hash : constant Positive := Find (Doc, "#", Doc'First);
      Mark : constant Natural := Find (Doc, "@", Doc'First);
      function Unit return String is (Doc (Doc'First .. (if Mark = 0 then Hash else Mark) - 1));
      Name : String := Unit;
   begin
      for C of Name loop
         if C = '.' then
            C := '-';
         end if;
      end loop;
      if Name'Length > 2 and then Name (Name'First + 1) = '-' and then Name (Name'First) in 'a' | 'g' | 'i' | 's' then
         Name (Name'First + 1) := '~';
      end if;
      return Name & (if Doc (Hash .. Doc'Last) = "#spec" then ".ads" else ".adb");
   end File_Of;

   --  The target in "board@<target>#...", or ""
   function Board_Of (Doc : String) return String is
      Mark : constant Natural := Find (Doc, "@", Doc'First);
   begin
      return (if Mark = 0 then "" else Doc (Mark + 1 .. Find (Doc, "#", Mark) - 1));
   end Board_Of;

   --  Is this an Ada file with a name that Doc_Of can turn into that of a document?
   function Is_Document (File : String) return Boolean is
     (Is_Ada (File) and then File'Length > 4
      and then (for all C of File (File'First .. File'Last - 4) =>
                  C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '~' | Character'Val (128) .. Character'Val (255)));

   --  The folder of the sources: "src", unless Ada files stand only beside the manifest
   function Sources_Of (Paths : String_Vectors.Vector; Root : String) return String is
     (if (for some P of Paths => Is_Ada (P) and then Inside (P, Join (Root, "src")))
        or else not (for some P of Paths => Is_Ada (P) and then Folder (P) = Root) then "src" else "");

   function Projects (Args : JSON.Value) return JSON.Value is
      Paths : constant String_Vectors.Vector := To_Vector (Args.Get ("paths"));
      Have  : constant String_Sets.Set := To_Set (Paths);

      --  boards/<target>/ belongs to the crate above it.
      function Part_Of_Another (Root : String) return Boolean is
        (File (Folder (Root)) = "boards" and then Have.Contains (Join (Folder (Folder (Root)), Manifest)));

      function Is_Program (Root : String) return Boolean is
        (for some P of Paths => Folder (P) = Join (Root, Sources_Of (Paths, Root))
           and then (Lower (File (P)) = "main.adb" or else (Root /= "" and then Lower (File (P)) = Lower (File (Root)) & ".adb"
                              and then not (for some Q of Paths => Q = Without (P, ".adb") & ".ads"))));

      function Entry_For (Root : String; Program : Boolean) return JSON.Value is
      begin
         return R : constant JSON.Value := JSON.New_Object do
            R.Set ("root", Root);
            R.Set ("program", Program);
         end return;
      end Entry_For;

      R : constant JSON.Value := JSON.New_Array;
   begin
      for Program in reverse Boolean loop
         for P of Paths loop
            if File (P) = Manifest and then not Part_Of_Another (Folder (P)) and then Is_Program (Folder (P)) = Program then
               R.Append (Entry_For (Folder (P), Program));
            end if;
         end loop;
      end loop;
      if R.Length = 0 and then (for some P of Paths => Is_Ada (P) and then Folder (P) in "" | "src") then
         R.Append (Entry_For ("", Is_Program ("")));
      end if;
      return R;
   end Projects;

   --  A source of the project: in its source folder, or a variant of Board
   function Belongs (Path, Root, Sources : String) return Boolean is
   begin
      if not Inside (Path, Root) or else not Is_Document (File (Path)) then
         return False;
      end if;
      declare
         R : constant String := Relative (Path, Root);
      begin
         if Starts (R, "boards/") then
            return Folder (R) /= "boards" and then Lower (File (R)) in "board.ads" | "board.adb";
         end if;
         return (if Sources = "" then Folder (R) = "" else Starts (R, Sources & "/"));
      end;
   end Belongs;

   function Wanted (Args : JSON.Value) return JSON.Value is
      Paths   : constant String_Vectors.Vector := To_Vector (Args.Get ("paths"));
      Root    : constant String := Args.Str ("root");
      Sources : constant String := Sources_Of (Paths, Root);
      R       : String_Vectors.Vector;
   begin
      for P of Paths loop
         if P = Join (Root, Manifest) or else Belongs (P, Root, Sources) then
            R.Append (P);
         end if;
      end loop;
      return To_JSON (R);
   end Wanted;

   --  An Ada identifier out of any text, such as the name of a folder or crate; "Project" if nothing is left of it
   function Identifier (Name : String) return String is
      R : Unbounded_String;
   begin
      for C of Name loop
         if C in 'a' .. 'z' | 'A' .. 'Z' or else (C in '0' .. '9' and then Length (R) > 0) then
            Append (R, C);
         elsif Length (R) > 0 and then Element (R, Length (R)) /= '_' then
            Append (R, '_');
         end if;
      end loop;
      if Length (R) > 0 and then Element (R, Length (R)) = '_' then
         Head (R, Length (R) - 1);
      end if;
      return (if Length (R) = 0 then "Project" else Unit_Case (To_String (R)));
   end Identifier;

   function Read (Args : JSON.Value) return JSON.Value is
      Paths      : constant String_Vectors.Vector := To_Vector (Args.Get ("paths"));
      Files      : constant String_Maps.Map := To_Map (Args.Get ("files"));
      Unreadable : constant String_Sets.Set := To_Set (Args.Get ("unreadable"));
      Ignore     : constant String_Sets.Set := To_Set (Args.Get ("ignore"));
      Boards     : constant JSON.Value := Args.Get ("boards");
      Root       : constant String := Args.Str ("root");
      Sources    : constant String := Sources_Of (Paths, Root);
      function Old_Manifest return String is
        (if Files.Contains (Join (Root, Manifest)) then Files (Join (Root, Manifest)) else "");
      Toml       : constant String := Old_Manifest;
      Name       : constant String := Manifests.Crate_Name (Toml);
      Title      : constant String := Manifests.Title (Toml);
      Targets    : String_Vectors.Vector;
      Known      : Boolean := False;
      Hals       : String_Vectors.Vector;                   --  the targets whose HAL the crate uses
      Crates     : String_Vectors.Vector;
      Docs       : String_Maps.Map;
      Places     : String_Maps.Map;
      Notes      : String_Vectors.Vector;
      Bad        : String_Maps.Map;                         --  documents whose file is unreadable

      function Board (I : Positive) return String is (Boards.Item (I).Str ("id"));
      function Is_Board (Id : String) return Boolean is (for some I in 1 .. Boards.Length => Board (I) = Id);

      --  Puts a file into the answer. The first file of a document counts, so the order of the calls decides
      --  between two.
      procedure Take (Path, Doc : String) is
      begin
         if Unreadable.Contains (Path) then
            Notes.Append (Path & " is not UTF-8 text. It was not opened and stays as it is.");
            Bad.Include (Doc, Path);
         elsif Files.Contains (Path) then
            if Docs.Contains (Doc) then
               Notes.Append (Path & " was not opened, because " & Places (Doc) & " holds the same unit.");
            else
               Docs.Insert (Doc, Files (Path));
               Places.Insert (Doc, Path);
            end if;
         end if;
      end Take;

      --  Is there anything in boards/<Id>/?
      function Has_Variant (Id : String) return Boolean is
        (for some P of Paths => Inside (P, Root) and then Starts (Relative (P, Root), "boards/" & Id & "/"));

      --  Is there a source of Board in it?
      function Has_Board (Id : String) return Boolean is
        (for some P of Paths => Belongs (P, Root, Sources) and then Starts (Relative (P, Root), "boards/" & Id & "/"));

      --  The target of a Board among the sources, or "" if that is not clear: that of the one HAL, or the only one
      --  without a Board. If there is just one target it is that one in any case; Take keeps a variant that is there.
      function Source_Board return String is
         R : String_Vectors.Vector;
      begin
         if Natural (Hals.Length) = 1 and then not Has_Board (Hals (1)) then
            return Hals (1);
         end if;
         for Id of Targets loop
            if not Has_Board (Id) then
               R.Append (Id);
            end if;
         end loop;
         return (if Natural (R.Length) = 1 then R (1) elsif Natural (Targets.Length) = 1 then Targets (1) else "");
      end Source_Board;

   begin
      if Unreadable.Contains (Join (Root, Manifest)) then
         Notes.Append (Join (Root, Manifest) & " is not UTF-8 text. Targets, runtime and crates are guessed.");
         Bad.Include ("", Join (Root, Manifest));
      end if;
      for Dependency of Manifests.Dependencies (Toml) loop
         for I in 1 .. Boards.Length loop
            if Boards.Item (I).Str ("hal") = Dependency then
               Hals.Append (Board (I));
            end if;
         end loop;
         if not Ignore.Contains (Dependency) and then not Crates.Contains (Dependency) then
            Crates.Append (Dependency);
         end if;
      end loop;

      --  Targets: as written by the IDE, else those with a variant of Board, else those whose HAL is used
      for Id of Manifests.Targets (Toml) loop
         if Is_Board (Id) and then not Targets.Contains (Id) then
            Targets.Append (Id);
            Known := True;
         elsif not Is_Board (Id) then
            Notes.Append ("This version does not know the target """ & Id & """.");
         end if;
      end loop;
      if Targets.Is_Empty then
         for I in 1 .. Boards.Length loop
            if Has_Variant (Board (I)) then
               Targets.Append (Board (I));
            end if;
         end loop;
      end if;
      if Targets.Is_Empty then
         Targets := Hals;
      end if;
      if Targets.Is_Empty then
         Targets.Append (Board (1));
         Notes.Append ("The project does not say what it runs on. Choose the targets in the top bar.");
      end if;

      --  Variants first: they win over a Board among the sources.
      for P of Paths loop
         if Belongs (P, Root, Sources) and then Starts (Relative (P, Root), "boards/") then
            declare
               R  : constant String := Relative (P, Root);
               Id : constant String := Split (R, '/').Element (2);
            begin
               if Is_Board (Id) then
                  Take (P, Doc_Of (File (P), Id));
               end if;
            end;
         end if;
      end loop;
      for P of Paths loop
         if Belongs (P, Root, Sources) and then not Starts (Relative (P, Root), "boards/") then
            if Lower (File (P)) not in "board.ads" | "board.adb" then
               Take (P, Doc_Of (File (P), ""));
            elsif Source_Board /= "" then
               Take (P, Doc_Of (File (P), Source_Board));
            else
               Notes.Append (P & " was not opened: it is not clear for which target it is. Move it to boards/<target>/.");
            end if;
         end if;
      end loop;

      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("name", (if Name = "" then Identifier (Args.Str ("name")) elsif Title /= "" then Title else Identifier (Name)));
         R.Set ("docs", To_JSON (Docs));
         R.Set ("paths", To_JSON (Places));
         R.Set ("sources", Sources);
         R.Set ("known", Known);
         R.Set ("notes", To_JSON (Notes));
         R.Set ("unreadable", To_JSON (Bad));
         declare
            S        : constant JSON.Value := JSON.New_Object;
            Profiles : constant String_Sets.Set := To_Set (Args.Get ("profiles"));
            Runtime  : constant String := Manifests.Runtime (Toml);
         begin
            S.Set ("targets", To_JSON (Targets));

            --  A crate that was not made here tells by its dependencies whether it has tasks.
            S.Set ("runtime",
                   (if Profiles.Contains (Runtime) then Runtime
                    elsif Manifests.Dependencies (Toml).Contains ("machine_tasking") and then Profiles.Contains ("light-tasking")
                    then "light-tasking" else "light"));
            S.Set ("crates", To_JSON (Crates));
            R.Set ("settings", S);
         end;
      end return;
   end Read;

   --  Sources first: each document is new, has to move, has changed or is gone. Then the derived files, where the
   --  rule is that a file which a person changed stays. Whether one did is told by deriving the files once more
   --  from the settings before: if the stored one is the same, nobody has touched it. Last come files that were
   --  derived before and no longer are.
   --
   --  New files go through Create, which notes those that are in the way. If there is one, the whole plan is
   --  dropped.
   function Plan (Args : JSON.Value) return JSON.Value is
      Root    : constant String := Args.Str ("root");
      Sources : constant String := Args.Str ("sources");
      Paths   : String_Maps.Map := To_Map (Args.Get ("paths"));
      Now     : constant String_Maps.Map := To_Map (Args.Get ("now"));
      Base    : constant String_Maps.Map := To_Map (Args.Get ("base"));
      Raw     : constant String_Maps.Map := To_Map (Args.Get ("raw"));         --  as it stands in the file
      Stored  : constant String_Maps.Map := To_Map (Args.Get ("stored"));      --  derived files that are there
      Exists  : constant String_Sets.Set := To_Set (Args.Get ("exists"));
      Same    : constant String_Maps.Map := To_Map (Args.Get ("same"));
      Derived : constant JSON.Value := Args.Get ("derived");
      Was     : constant JSON.Value := Args.Get ("was");
      Files   : constant JSON.Value := JSON.New_Array;
      Taken   : String_Vectors.Vector;                      --  files in the way that are not the project's

      procedure Write (Path, Action, Text, Doc : String) is
         F : constant JSON.Value := JSON.New_Object;
      begin
         F.Set ("path", Path);
         F.Set ("action", Action);
         if Action /= "delete" then
            F.Set ("text", Text);
         end if;
         if Doc /= "" then
            F.Set ("doc", Doc);
         end if;
         Files.Append (F);
      end Write;

      --  A new file. Text of what stands there already is known only for a repeated attempt, see "same".
      procedure Create (Path, Text, Doc : String) is
      begin
         if Exists.Contains (Path) and then Same.Contains (Path) and then Unix (Same (Path)) = Unix (Text) then
            return;                                         --  written by an attempt that failed half way
         elsif Exists.Contains (Path) then
            Taken.Append (Path);
         end if;
         Write (Path, "create", Text, Doc);
      end Create;

      --  Text with CR LF if Like has them, so that a change of one line does not change all lines of the file
      function With_Line_Ends (Text, Like : String) return String is
         N : Natural := 0;
      begin
         if Find (Like, CR & LF, Like'First) = 0 or else Find (Text, [1 => CR], Text'First) > 0 then
            return Text;
         end if;
         for C of Text loop
            N := N + (if C = LF then 2 else 1);
         end loop;
         return R : String (1 .. N) do
            N := 0;
            for C of Text loop
               if C = LF then
                  N := N + 1;
                  R (N) := CR;
               end if;
               N := N + 1;
               R (N) := C;
            end loop;
         end return;
      end With_Line_Ends;

      --  Several targets need several units Board, and no build finds the right one among the sources.
      function Has_To_Move (Doc : String) return Boolean is
        (Board_Of (Doc) /= "" and then Args.Get ("settings").Get ("targets").Length > 1
         and then not Starts (Relative (Paths (Doc), Root), "boards/"));

      function Settings_Differ return Boolean is (not Args.Get ("settings").Same (Args.Get ("before")));

      --  { path : text } or { path : { text, always } }; a path that starts with "/" counts from the top of the
      --  repository.
      function Text_Of (Entries : JSON.Value; Name : String) return String is
        (if Entries.Is_Null or else Entries.Get (Name).Is_Null then ""
         elsif Entries.Get (Name).Kind in JSON.String_Kind then Entries.Get (Name).Str else Entries.Get (Name).Str ("text"));
      function Always (Entries : JSON.Value; Name : String) return Boolean is
        (Entries.Get (Name).Kind in JSON.Object_Kind and then Entries.Get (Name).Bool ("always"));
      function Place (Name : String) return String is
        (if Starts (Name, "/") then Name (Name'First + 1 .. Name'Last) else Join (Root, Name));

      --  Is the file at Path as it was derived from the settings before? Line ends do not count, because Git for
      --  Windows changes them. Earlier versions did not write the project's name into the manifest.
      function As_Derived (Path, Name : String) return Boolean is
        (Text_Of (Was, Name) /= ""
         and then (Unix (Stored (Path)) = Unix (Text_Of (Was, Name))
                   or else (Name = Manifest and then Unix (Stored (Path)) = Manifests.Without_Title (Text_Of (Was, Name)))));

      --  A crate that was not made here gets none of the derived files with its first change, only once a CI file is
      --  added.
      function Made_Here return Boolean is
      begin
         if Args.Get ("base").Is_Null or else Base.Is_Empty or else Stored.Contains (Place (Script))
           or else (Stored.Contains (Place (Manifest)) and then As_Derived (Place (Manifest), Manifest))
         then
            return True;
         end if;
         for I in 1 .. (if Derived.Is_Null then 0 else Derived.Length) loop
            if Starts (Derived.Name (I), "/") and then not Stored.Contains (Place (Derived.Name (I))) then
               return True;
            end if;
         end loop;
         return False;
      end Made_Here;
      Complete : constant Boolean := Made_Here;

   begin
      for C in Now.Iterate loop
         declare
            Doc  : constant String := String_Maps.Key (C);
            Text : constant String := String_Maps.Element (C);
         begin
            if not Base.Contains (Doc) then
               declare
                  Board : constant String := Board_Of (Doc);
                  Path  : constant String :=
                    Join (Root, Join ((if Board = "" then Sources else "boards/" & Board), File_Of (Doc)));
               begin
                  Paths.Include (Doc, Path);
                  Create (Path, Text, Doc);
               end;
            elsif Has_To_Move (Doc) then
               declare
                  Old  : constant String := Paths.Element (Doc);
                  Path : constant String := Join (Root, "boards/" & Board_Of (Doc) & "/" & File_Of (Doc));
                  function Before return String is (if Raw.Contains (Doc) then Raw (Doc) else Text);
                  Was  : constant String := Before;
               begin
                  Paths.Include (Doc, Path);
                  Create (Path, (if Base (Doc) = Text then Was else With_Line_Ends (Text, Was)), Doc);
                  Write (Old, "delete", "", Doc);
               end;
            elsif Base (Doc) /= Text then
               Write (Paths (Doc), "update", With_Line_Ends (Text, (if Raw.Contains (Doc) then Raw (Doc) else "")), Doc);
            end if;
         end;
      end loop;
      for C in Base.Iterate loop
         if not Now.Contains (String_Maps.Key (C)) and then Paths.Contains (String_Maps.Key (C)) then
            Write (Paths (String_Maps.Key (C)), "delete", "", String_Maps.Key (C));
            Paths.Delete (String_Maps.Key (C));
         end if;
      end loop;

      for I in 1 .. (if Derived.Is_Null then 0 else Derived.Length) loop
         declare
            Name : constant String := Derived.Name (I);
            Path : constant String := Place (Name);
            Text : constant String := Text_Of (Derived, Name);
         begin
            if not Stored.Contains (Path) then
               if Name = Ignored and then Exists.Contains (Path) then
                  null;                                     --  the repository came with one
               elsif Complete or else Name = Manifest or else Starts (Name, "/") then
                  Create (Path, Text, "");
               end if;
            elsif Unix (Stored (Path)) = Unix (Text) then
               null;
            elsif Always (Derived, Name) or else As_Derived (Path, Name) then
               Write (Path, "update", (if Name = Script then Text else With_Line_Ends (Text, Stored (Path))), "");      --  sh needs LF
            elsif Name = Manifest and then Settings_Differ then
               --  Somebody else wrote this manifest, or added to it: only what the IDE is responsible for changes.
               declare
                  Needs  : constant String_Vectors.Vector := To_Vector (Args.Get ("needs"));
                  Needed : constant String_Vectors.Vector := To_Vector (Args.Get ("needed"));
                  Add    : String_Vectors.Vector;
                  Remove : String_Vectors.Vector;
               begin
                  for N of Needs loop
                     if not Needed.Contains (N) then
                        Add.Append (N);
                     end if;
                  end loop;
                  for N of Needed loop
                     if not Needs.Contains (N) then
                        Remove.Append (N);
                     end if;
                  end loop;
                  Write (Path, "update",
                         Manifests.Changed (Stored (Path), To_Vector (Args.Get ("settings").Get ("targets")),
                                            Args.Get ("settings").Str ("runtime"), Add, Remove,
                                            Like => (if Complete then Text & LF & Text_Of (Was, Manifest) else "")), "");
               end;
            end if;                                         --  changed by hand: it stays
         end;
      end loop;

      --  No longer derived, and nobody has changed it
      for I in 1 .. (if Was.Is_Null then 0 else Was.Length) loop
         declare
            Path : constant String := Place (Was.Name (I));
         begin
            if (Derived.Is_Null or else not Derived.Has (Was.Name (I))) and then Stored.Contains (Path)
              and then As_Derived (Path, Was.Name (I))
            then
               Write (Path, "delete", "", "");
            end if;
         end;
      end loop;

      return R : constant JSON.Value := JSON.New_Object do
         if Taken.Is_Empty then
            R.Set ("files", Files);
            R.Set ("paths", To_JSON (Paths));
         else
            R.Set ("problem", To_JSON (Taken));
         end if;
      end return;
   end Plan;

end Storage.Layout;
