--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Containers.Indefinite_Hashed_Sets;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
with Images;
with JSON.Files;
with Kits;                  use Kits;
with Long_Texts;
with Reports;
with Texts;                 use Texts;

package body Plans is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   use JSON;

   package String_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package String_Sets is new Ada.Containers.Indefinite_Hashed_Sets (String, Ada.Strings.Hash, "=");
   package Ordered_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   package Unit_Maps is new
     Ada.Containers.Indefinite_Hashed_Maps
       (String, String_Vectors.Vector, Ada.Strings.Hash, "=", String_Vectors."=");

   type Tasks_Of_Job is (Compile, Bind, Bind_Again, Compile_Binder_File, Link);

   --  File: the one to compile
   type Job (Name_Length : Natural) is record
      Work : Tasks_Of_Job;
      File : String (1 .. Name_Length);
   end record;
   package Job_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, Job);

   function File_Of (J : Job) return String is (J.File);

   --  As the result of a function it does not lie on the stack, see Long_Texts.
   function To_Compile (Name : String) return Job is
   begin
      return J : Job (Name'Length) do
         J.Work := Compile;
         J.File := Name;
      end return;
   end To_Compile;

   type Plan is limited record
      K          : Kit;
      Main       : Unbounded_String;
      App        : Text_Maps.Map;           --  the files of the project
      Library    : String_Sets.Set;         --  the files in /lib
      Crates     : JSON.Value;
      Crate_Of   : Index_Maps.Map;          --  file to the index of its crate
      Crates_Key : Unbounded_String;        --  stands for all crates and their versions
      Keep       : Boolean;                 --  results of libraries and crates hold for other projects too
      Jobs       : Job_Vectors.Vector;
      Running    : Natural := 0;            --  compile jobs
      Seen       : String_Sets.Set;         --  files that are or were being compiled
      Compiled   : Unit_Maps.Map;           --  by file name without ending: the files each needs
      Problems   : JSON.Value;
      Noted      : String_Sets.Set;         --  the key of each problem
      Failed     : Natural := 0;            --  the first job that failed for another reason than the program's
      Has_Kernel : Boolean := False;        --  the program starts the kernel for tasks
   end record;
   type Plan_Access is access Plan;
   procedure Free is new Ada.Unchecked_Deallocation (Plan, Plan_Access);

   function Hash (N : Positive) return Ada.Containers.Hash_Type is (Ada.Containers.Hash_Type (N));
   package Plan_Maps is new Ada.Containers.Hashed_Maps (Positive, Plan_Access, Hash, "=");
   Plans       : Plan_Maps.Map;
   Last_Number : Natural := 0;

   function New_Step return JSON.Value is
   begin
      return S : constant JSON.Value := New_Object do
         S.Set ("say", New_Array);
         S.Set ("run", New_Array);
      end return;
   end New_Step;

   --  Compiled and Known are left out if Known is 0.
   procedure Say (Step : JSON.Value; Text : String; Compiled, Known : Natural := 0) is
      One : constant JSON.Value := New_Array;
   begin
      One.Append (+Text);
      if Known > 0 then
         One.Append (+Compiled);
         One.Append (+Known);
      end if;
      Step.Get ("say").Append (One);
   end Say;

   procedure Finish (Step : JSON.Value; Name : String; Result : JSON.Value) is
      E : constant JSON.Value := New_Object;
   begin
      E.Set (Name, Result);
      Step.Set ("end", E);
   end Finish;

   function Path (Base, Ending : String) return String is ("/" & Base & Ending);

   --  An array of one or more strings
   function Strings (A : String; B : String := "") return JSON.Value is
   begin
      return L : constant JSON.Value := New_Array do
         L.Append (+A);
         if B /= "" then
            L.Append (+B);
         end if;
      end return;
   end Strings;

   --  Adds a job to the plan and to the step
   procedure Run
     (P : in out Plan; Step : JSON.Value; What : Job; Tool : String; Args : JSON.Value; Sources : Boolean;
      Files, Outputs : JSON.Value; Read, Key, Source : String := "")
   is
      J : constant JSON.Value := New_Object;
   begin
      P.Jobs.Append (What);
      J.Set ("id", P.Jobs.Last_Index);
      J.Set ("tool", Tool);
      J.Set ("args", Args);
      J.Set ("sources", Sources);
      J.Set ("files", Files);
      J.Set ("outputs", Outputs);
      if Read /= "" then
         J.Set ("read", Read);
      end if;
      if Key /= "" then
         J.Set ("key", Key);
      end if;
      if Source /= "" then
         J.Set ("source", Source);
      end if;
      Step.Get ("run").Append (J);
   end Run;

   --  Options that let the compiler and the binder find the sources of crates
   function Crate_Folder (P : Plan) return JSON.Value is (List (if P.Crate_Of.Is_Empty then "" else "-I/crates"));

   -----------------
   -- Compilation --
   -----------------

   --  Where the source of a unit lies that has to be compiled; "" if it is one of the runtime, which is compiled, or
   --  nowhere. What the project has comes first, then crates, then the kit's library.
   function Where (P : Plan; File : String) return String is
     (if P.App.Contains (File) then "/app/" & File
      elsif P.Crate_Of.Contains (File) then "/crates/" & File
      elsif P.Library.Contains (File) then "/lib/" & File
      else "");

   --  Project units get GNAT's usual warnings, but not the one on GNAT's own units: boards for the Uno need one.
   --  With -g the ELF file says which line each subprogram comes from, for its costs (src/platform/costs.js). The image
   --  is the same without.
   procedure Compile (P : in out Plan; Step : JSON.Value; File : String) is
      Is_Own : constant Boolean := P.App.Contains (File);
      Crate  : constant Index_Maps.Cursor := P.Crate_Of.Find (File);
      Is_Of_Crate : constant Boolean := not Is_Own and then Index_Maps.Has_Element (Crate);
      Flags  : constant JSON.Value := New_Array;
   begin
      Append_All (Flags, Description (P.K).Get ("flags"));
      if Is_Own then
         Append_All (Flags, List ("-g -gnatwI -gnatW8 -gnat2022"));
      else
         if Is_Of_Crate then
            Append_All (Flags, P.Crates.Item (Index_Maps.Element (Crate)).Get ("switches"));
         end if;
         Append_All (Flags, List ("-gnatws"));
      end if;
      P.Running := P.Running + 1;
      Run
        (P, Step, To_Compile (File), "gnat1",
         Compiler_Arguments (Description (P.K), Flags, Where (P, File), Crate_Folder (P)),
         Sources => True,
         Files   => New_Array,
         Outputs => Strings (Path (Base (File), ".ali"), Path (Base (File), ".bc")),
         Read    => Path (Base (File), ".ali"),
         Key     =>
           (if Is_Own or else not P.Keep then ""
            elsif Is_Of_Crate then To_String (P.Crates_Key) & "/" & File
            else File),
         Source  => (if Is_Of_Crate then Where (P, File) else ""));
   end Compile;

   --  Compiles the unit that File belongs to, unless that has begun: its body, or the spec if there is no body
   procedure Visit (P : in out Plan; Step : JSON.Value; File : String) is
      Body_File : constant String := Base (File) & ".adb";
      function Existing return String is
        (if Where (P, Body_File) /= "" then Body_File elsif Where (P, File) /= "" then File else "");
      Found     : constant String := Existing;
   begin
      if Found /= "" and then not P.Seen.Contains (Found) then
         P.Seen.Insert (Found);
         Compile (P, Step, Found);
      end if;
   end Visit;

   --  Files of the units that an .ali file says are used, from its lines "W machine%s  machine.adb  machine.ali" and
   --  "Z ..." (the same for units that are only needed implicitly). Generic units such as Ada.Unchecked_Deallocation
   --  have no file in their line.
   function Needs (ALI : String) return String_Vectors.Vector is
      I : Integer := ALI'First;
      E : Integer;
   begin
      return Files : String_Vectors.Vector do
         while I in ALI'Range loop
            if Is_At (ALI, "W ", I) or else Is_At (ALI, "Z ", I) then
               I := After_Visible (ALI, I + 2);
               while I <= ALI'Last and then ALI (I) in ' ' | ASCII.HT loop
                  I := I + 1;
               end loop;
               E := After_Visible (ALI, I);
               if E - I > 4 and then ALI (E - 4 .. E - 1) in ".ads" | ".adb" then
                  Files.Append (ALI (I .. E - 1));
               end if;
            end if;
            I := Find (ALI, [1 => LF], I);
            exit when I = 0;
            I := I + 1;
         end loop;
      end return;
   end Needs;

   --  Adds messages to the problems, each once. Those that crates are to blame for get the name of the crate.
   procedure Note (P : in out Plan; Messages : JSON.Value) is

      --  The same for the same message at the same place. No file has an end of line in its name.
      function Key (M : JSON.Value) return String is
        (M.Str ("file") & LF & JSON.Files.Image (M.Get ("line")) & LF & JSON.Files.Image (M.Get ("col")) & LF & M.Str ("msg"));

   begin
      for I in 1 .. Messages.Length loop
         declare
            M    : constant JSON.Value := Messages.Item (I);
            File : constant String := M.Str ("by", M.Str ("file"));
         begin
            if P.Crate_Of.Contains (File) and then not P.App.Contains (File) then
               M.Set ("crate", P.Crates.Item (P.Crate_Of (File)).Str ("name"));
            end if;
            if not P.Noted.Contains (Key (M)) then
               P.Noted.Insert (Key (M));
               P.Problems.Append (M);
            end if;
         end;
      end loop;
   end Note;

   procedure Start_Binding (P : in out Plan; Step : JSON.Value);

   --  Goes on once nothing is being compiled any more
   procedure Check_Compiled (P : in out Plan; Step : JSON.Value) is
   begin
      if P.Running > 0 then
         null;
      elsif Reports.Has_Error (P.Problems) then
         Finish (Step, "errors", P.Problems);
      elsif P.Failed > 0 then
         Finish (Step, "failed", +P.Failed);
      else
         Start_Binding (P, Step);
      end if;
   end Check_Compiled;

   procedure Compiled
     (P : in out Plan; Step : JSON.Value; Number : Positive; Is_Good : Boolean; Output : String; Data : Bridge.Bytes)
   is
      File     : constant String := File_Of (P.Jobs.Element (Number));
      Is_Own   : constant Boolean := P.App.Contains (File);
      Messages : constant JSON.Value :=
        (if Is_Good and then not Is_Own then New_Array else Reports.Messages (Output));
   begin
      Note (P, Messages);
      if Is_Good then
         P.Compiled.Include (Base (File), Needs (Bridge.To_String (Data)));
         Say (Step, "Compile " & Base (File), Natural (P.Compiled.Length), Natural (P.Seen.Length));
         for F of P.Compiled (Base (File)) loop
            Visit (P, Step, F);
         end loop;
      elsif not Reports.Has_Error (Messages) then
         declare
            Source  : Text_Maps.Map;
            Because : JSON.Value;
         begin
            if not Is_Own and then P.Crate_Of.Contains (File) then
               Source.Insert (File, Bridge.To_String (Data));
               Because := Reports.Explanation (Output, Source);
            else
               Because := Reports.Explanation (Output, P.App);
            end if;
            if not Because.Is_Null then
               Note (P, Because);
            elsif P.Failed = 0 then
               P.Failed := Number;
            end if;
         end;
      end if;
      P.Running := P.Running - 1;
      Check_Compiled (P, Step);
   end Compiled;

   ----------------------
   -- Binding, linking --
   ----------------------

   Binder_Spec : constant String := "/b__main.ads";
   Binder_Body : constant String := "/b__main.adb";
   Binder_Code : constant String := "/b__main.bc";

   procedure Bind (P : in out Plan; Step : JSON.Value; Is_Again : Boolean) is
      Args : constant JSON.Value := List ("-F -nostdlib -nostdinc -I/ -I/app");
      ALIs : constant JSON.Value := New_Array;
   begin
      Append_All (Args, Crate_Folder (P));
      Append_All (Args, List ("-I/lib -I/rts"));
      Args.Append (+(To_String (P.Main) & ".ali"));
      if Is_Again then
         Args.Append (+"s-taprob.ali");
      end if;
      Append_All (Args, List ("-o b__main.adb"));
      for C in P.Compiled.Iterate loop
         ALIs.Append (+Path (Unit_Maps.Key (C), ".ali"));
      end loop;
      Run
        (P, Step, (0, (if Is_Again then Bind_Again else Bind), ""), "gnatbind", Args,
         Sources => True,
         Files   => ALIs,
         Outputs => Strings (Binder_Spec, Binder_Body),
         Read    => Binder_Spec);
   end Bind;

   procedure Start_Binding (P : in out Plan; Step : JSON.Value) is
   begin
      Say (Step, "Bind");
      Step.Set ("phase", "bind");
      Bind (P, Step, Is_Again => False);
   end Start_Binding;

   --  Is Unit in the list of units that the binder's file has as comments?
   function Is_Bound (Spec, Unit : String) return Boolean is
      I    : Natural := Find (Spec, Unit & "%", Spec'First);
      From : Integer;
   begin
      while I > 0 loop
         From := I;
         while From > Spec'First and then Spec (From - 1) in ' ' | ASCII.HT loop
            From := From - 1;
         end loop;
         if From < I and then From > Spec'First + 1 and then Spec (From - 2 .. From - 1) = "--" then
            From := From - 2;
            while From > Spec'First and then Spec (From - 1) in ' ' | ASCII.HT loop
               From := From - 1;
            end loop;
            if From = Spec'First or else Spec (From - 1) in LF | ASCII.CR then
               return True;
            end if;
         end if;
         I := Find (Spec, Unit & "%", I + 1);
      end loop;
      return False;
   end Is_Bound;

   procedure Bound (P : in out Plan; Step : JSON.Value; Is_Again : Boolean; Spec : String) is
      Flags  : constant JSON.Value := List ("-g -gnatA -gnatws");
      Of_Kit : constant JSON.Value := Description (P.K).Get ("flags");
   begin
      P.Has_Kernel := Has_Tasks (P.K) and then Is_Bound (Spec, "system.tasking");
      --  System.Multiprocessors alone needs the kernel but does not start it. System.Tasking.Protected_Objects does.
      if Has_Tasks (P.K)
        and then not Is_Again
        and then not P.Has_Kernel
        and then Is_Bound (Spec, "system.os_interface")
      then
         Bind (P, Step, Is_Again => True);
         return;
      end if;
      for I in 1 .. Natural'Min (2, Of_Kit.Length) loop
         Flags.Append (Of_Kit.Item (I));
      end loop;
      Run
        (P, Step, (0, Compile_Binder_File, ""), "gnat1",
         Compiler_Arguments (Description (P.K), Flags, Binder_Body, New_Array),
         Sources => True,
         Files   => Strings (Binder_Spec, Binder_Body),
         Outputs => Strings (Binder_Code));
   end Bound;

   --  The object files of the units that the main procedure needs, and that of the binder. Sorted: units finish in any
   --  order, and the image must not depend on it.
   function Used (P : Plan) return Ordered_Sets.Set is
      Files : Ordered_Sets.Set := Ordered_Sets.To_Set (Binder_Code);

      procedure Follow (Unit : String) is
         Object : constant String := Path (Unit, ".bc");
      begin
         if P.Compiled.Contains (Unit) and then not Files.Contains (Object) then
            Files.Insert (Object);
            for F of P.Compiled (Unit) loop
               Follow (Base (F));
            end loop;
         end if;
      end Follow;

   begin
      Follow (To_String (P.Main));
      return Files;
   end Used;

   --  Without tasks, protected objects or Ada.Real_Time nothing starts the kernel. Its library would still replace the
   --  secondary stack by that of a task that does not exist. So such programs get what the kit without tasks has.
   --
   --  GNAT LLVM numbers the alias tags of a type anew in every unit. Compared across units they say that a store and a
   --  load of one object are unrelated, and the store is lost. Hence -enable-tbaa=false.
   procedure Start_Linking (P : in out Plan; Step : JSON.Value) is
      K       : constant JSON.Value := Description (P.K);
      Runtime : constant JSON.Value := Description (if P.Has_Kernel then P.K else Without_Tasks (P.K));
      Args    : constant JSON.Value := List ("--gc-sections");
      Files   : constant JSON.Value := New_Array;
   begin
      for F of Used (P) loop
         Files.Append (+F);
      end loop;
      Append_All (Args, Runtime.Get ("link"));
      Append_All (Args, List ("--lto-O2 -mllvm -enable-tbaa=false -mllvm -stack-size-section"));
      Args.Append (+("-plugin-opt=mcpu=" & K.Str ("cpu")));
      Append_All (Args, K.Get ("start"));
      Append_All (Args, Files);
      Append_All (Args, List ("--start-group"));
      Append_All (Args, Runtime.Get ("libs"));
      Append_All (Args, List ("--end-group -o /main.elf"));
      Say (Step, "Link");
      Step.Set ("phase", "link");
      Run
        (P, Step, (0, Link, ""), "ld.lld", Args,
         Sources => False,
         Files   => Files,
         Outputs => Strings ("/main.elf"),
         Read    => "/main.elf");
   end Start_Linking;

   procedure Linked (P : Plan; Step : JSON.Value; Elf : Bridge.Bytes) is
      Made : constant JSON.Value := New_Object;
   begin
      Images.Make (Description (P.K).Str ("board"), Elf, Made);
      Made.Set ("problems", P.Problems);
      Made.Set ("stack", Description (P.K).Get ("stack"));
      Made.Set ("tasks", P.Has_Kernel);
      Made.Set ("units", Natural (Used (P).Length));
      Finish (Step, "made", Made);
   exception
      when E : Images.Not_Startable =>
         Finish (Step, "wrong", +Ada.Exceptions.Exception_Message (E));
   end Linked;

   --  The binder or the linker has failed: is it the program's fault?
   procedure Blame (P : in out Plan; Step : JSON.Value; Number : Positive; Output : String) is
      Because : constant JSON.Value := Reports.Explanation (Output, P.App);
      Misfit  : constant JSON.Value := Reports.Misfit (Output);
   begin
      if not Because.Is_Null then
         Note (P, Because);
         Finish (Step, "errors", P.Problems);
      elsif not Misfit.Is_Null then
         Finish (Step, "misfit", Misfit);
      else
         Finish (Step, "failed", +Number);
      end if;
   end Blame;

   -----------
   -- Calls --
   -----------

   function Start (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
      Step   : constant JSON.Value := New_Step;
      Crates : constant JSON.Value := Args.Get ("crates");
      Files  : constant JSON.Value := Args.Get ("texts");
      New_P  : Plan_Access := new Plan;
      P      : Plan renames New_P.all;

      Runtime : String_Sets.Set;

      procedure Read_Names (Into : in out String_Sets.Set; Names : JSON.Value) is
      begin
         for I in 1 .. Names.Length loop
            Into.Include (Names.Item (I).Str);
         end loop;
      end Read_Names;

      --  Does File take the place of one that comes with the kit?
      function Replaces (File : String) return Boolean is
        (P.Library.Contains (File) or else Runtime.Contains (File));

   begin
      P.K := Named (Args.Str ("kit"));
      P.Main := To_Unbounded_String (Args.Str ("main"));
      P.App := To_Map (Files, Data);
      Read_Names (P.Library, Args.Get ("lib"));
      Read_Names (Runtime, Args.Get ("rts"));
      P.Crates := Crates;
      P.Problems := New_Array;
      for I in 1 .. Crates.Length loop
         declare
            C : constant JSON.Value := Crates.Item (I);
         begin
            Append (P.Crates_Key, (if I = 1 then "" else ",") & C.Str ("name") & "@" & C.Str ("id"));
            for K in 1 .. C.Get ("files").Length loop
               P.Crate_Of.Include (C.Get ("files").Item (K).Str, I);
            end loop;
         end;
      end loop;
      P.Keep :=
        not (for some C in P.App.Iterate =>
               Replaces (Text_Maps.Key (C)) or else P.Crate_Of.Contains (Text_Maps.Key (C)))
        and then not (for some C in P.Crate_Of.Iterate => Replaces (Index_Maps.Key (C)));

      Visit (P, Step, To_String (P.Main) & ".adb");
      for I in 1 .. Files.Length loop
         Visit (P, Step, Files.Item (I).Item (1).Str);
      end loop;
      Check_Compiled (P, Step);
      Last_Number := Last_Number + 1;
      Plans.Insert (Last_Number, New_P);
      Step.Set ("plan", Last_Number);
      return Step;
   exception
      when others =>
         Free (New_P);
         raise;
   end Start;

   function Next (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
      Number  : constant Integer := Args.Int ("plan");
      Job_Id  : constant Integer := Args.Int ("job");
      Step    : constant JSON.Value := New_Step;
      Is_Good : constant Boolean := Args.Int ("code") = 0;

      --  What a tool said before it broke down explains nothing.
      Output  : constant String := (if Args.Bool ("trapped") then "" else Args.Str ("out"));

      procedure Go_On (P : in out Plan; Work : Tasks_Of_Job) is
      begin
         case Work is
            when Compile =>
               Compiled (P, Step, Job_Id, Is_Good, Output, Data);

            when Bind | Bind_Again =>
               if Is_Good then
                  Bound (P, Step, Work = Bind_Again, Bridge.To_String (Data));
               else
                  Blame (P, Step, Job_Id, Output);
               end if;

            when Compile_Binder_File =>
               if Is_Good then
                  Start_Linking (P, Step);
               else
                  Finish (Step, "failed", +Job_Id);
               end if;

            when Link =>
               if Is_Good then
                  Linked (P, Step, Data);
               else
                  Blame (P, Step, Job_Id, Output);
               end if;
         end case;
      end Go_On;

   begin
      if Number < 1 or else not Plans.Contains (Number) then
         raise Constraint_Error with "no plan" & Number'Image;
      end if;
      declare
         P : Plan renames Plans.Element (Number).all;
      begin
         if Job_Id not in 1 .. P.Jobs.Last_Index then
            raise Constraint_Error with "no job" & Job_Id'Image;
         end if;
         Go_On (P, P.Jobs.Element (Job_Id).Work);
      end;
      return Step;
   end Next;

   procedure Forget (Number : Integer) is
      P : Plan_Access;
   begin
      if Number > 0 and then Plans.Contains (Number) then
         P := Plans (Number);
         Plans.Delete (Number);
         Free (P);
      end if;
   end Forget;

end Plans;
