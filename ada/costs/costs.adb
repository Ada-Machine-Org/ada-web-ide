--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Ada_Names;
with Bridge;
with Chip_Registers;
with Decoder;
with Listings;
with Long_Texts;
with Printouts;
with Stack_Flow;
with Program_Image;
with Debug_Lines;
with JSON;

package body Costs is

   use Ada.Characters.Handling, Ada.Strings.Fixed, Ada.Strings.Unbounded, Ada_Names;
   use type Program_Image.Word, Program_Image.Half;

   None : Integer renames Program_Image.None;

   --  Why a total has no limit (Recursion) or is only a lower bound; the names go to the page in lower case.
   type Reasons is (Recursion, Data, Calls, Stack, Unknown);

   --  The subprogram each reason comes from, or None
   type Places is array (Reasons) of Integer;

   --  See Settle
   type Phases is (Untouched, Open, Done);

   --  Usual leaves out what runs only once a check fails or an exception is raised.
   type Views is (Usual, Failing);

   type Bound is record
      Total   : Natural := 0;                               --  meaningless with Recursion
      Deepest : Integer := None;                            --  the callee on the deepest path
      Why     : Places := [others => None];
   end record;
   type Bounds is array (Views) of Bound;

   type Cost is record
      Phase        : Phases := Untouched;
      Flow         : Stack_Flow.Result;
      Instructions : Natural := 0;
      Whole        : Bounds;
   end record;
   package Cost_Vectors is new Ada.Containers.Vectors (Natural, Cost);
   All_Costs : Cost_Vectors.Vector;                         --  with the indices of Program_Image.Subprograms

   --  Stack -----------------------------------------------------------------------------------------------------------

   --  the return address: AVR's call pushes it, Thumb's and RISC-V's leave it in a register
   function Lead return Natural is (if Program_Image."=" (Program_Image.Processor, Program_Image.AVR) then 2 else 0);

   --  Whether subprogram I runs only because of an exception. In the light runtimes it is the handler that ends the
   --  program. The embedded ones raise exceptions, look for a handler, and are called at its begin and end.
   function Is_Exceptional (I : Natural) return Boolean is
      Name : constant String := To_String (Program_Image.Subprograms (I).Name);

      function Starts (Prefix : String) return Boolean
        is (Name'Length >= Prefix'Length and then Name (Name'First .. Name'First + Prefix'Length - 1) = Prefix);
   begin
      return Name = "__gnat_last_chance_handler"
        or else Starts ("__gnat_rcheck_") or else Starts ("__gnat_raise_") or else Starts ("__gnat_reraise_")
        or else Starts ("ada__exceptions__raise_") or else Starts ("ada__exceptions__reraise_")
        or else Starts ("__gnat_begin_handler") or else Starts ("__gnat_end_handler")
        or else Starts ("_Unwind_");
   end Is_Exceptional;

   --  What a callee whose own bound is known adds to its caller's
   procedure Include (B : in out Bound; Callee : Natural; Of_Callee : Bound; C : Stack_Flow.Call) is
      --  The callee's total contains the return address on AVR; so does the depth of a call, and a jump pushes none.
      Sum : constant Natural := C.Depth + Of_Callee.Total - Lead;
   begin
      if (Sum > B.Total or else (C.Jump and then Sum = B.Total and then B.Deepest = None))
        and then B.Why (Recursion) = None then
         B.Total := Sum;
         B.Deepest := Callee;
      end if;

      --  Reasons go up with every call, also from subprograms that are not on the deepest path: they might be.
      for R in Reasons loop
         if B.Why (R) = None and then Of_Callee.Why (R) /= None then
            B.Why (R) := Of_Callee.Why (R);
            if R = Recursion then
               B.Deepest := Callee;
            end if;
         end if;
      end loop;
   end Include;

   --  Adds up what subprogram I needs together with what it calls. For_Unknown stands for a callee whose address comes
   --  from data, None if nothing is known about it. A callee that is still Open closes a circle.
   procedure Gather (I : Natural; F : Stack_Flow.Result; Whole : out Bounds; For_Unknown : Integer := None) is
   begin
      Whole := [others => (Total => F.Followed, others => <>)];
      for B of Whole loop
         if F.Dynamic or else F.Dynamic_Later then
            B.Why (Data) := I;
         end if;
         if F.Replaced then
            B.Why (Stack) := I;
         end if;
         if F.Strange then
            B.Why (Unknown) := I;
         end if;
      end loop;
      for C of F.Calls loop
         declare
            Callee : constant Integer := (if C.Known then Program_Image.Entry_At (C.Target) else For_Unknown);
         begin
            for V in Views loop
               if Callee = None then
                  if Whole (V).Why (Calls) = None then
                     Whole (V).Why (Calls) := I;
                  end if;
               elsif V = Usual and then Is_Exceptional (Callee) then
                  null;
               elsif All_Costs (Callee).Phase = Open then
                  if not C.Jump then                        --  jumps back and forth need no stack
                     Whole (V).Why (Recursion) := Callee;
                     Whole (V).Deepest := Callee;
                  end if;
               else
                  Include (Whole (V), Callee, All_Costs (Callee).Whole (V), C);
               end if;
            end loop;
         end;
      end loop;
      for B of Whole loop
         B.Total := B.Total + Lead;
      end loop;
   end Gather;

   --  Works out the costs of subprogram I, after those of all it calls: depth first through the calls. A subprogram is
   --  Open from the start of its own Settle to the end, so a call to one that is Open closes a circle, which is
   --  recursion. Every member of the circle gets this reason: one of its callees in the circle is either Open, or Done
   --  and has it. A total is the greatest of the frame and, over all calls, the depth at the call plus that of
   --  the callee.
   procedure Settle (I : Natural) is
      F     : constant Stack_Flow.Result := Stack_Flow.Follow (I);
      Whole : Bounds;
   begin
      while All_Costs.Last_Index < I loop
         All_Costs.Append (Cost'(others => <>));
      end loop;
      All_Costs (I).Phase := Open;
      for C of F.Calls loop
         if C.Known then
            declare
               Callee : constant Integer := Program_Image.Entry_At (C.Target);
            begin
               --  Entry_At may have added a subprogram that has no element in All_Costs yet; Settle appends it.
               if Callee /= None and then (Callee > All_Costs.Last_Index or else All_Costs (Callee).Phase = Untouched) then
                  Settle (Callee);
               end if;
            end;
         end if;
      end loop;
      Gather (I, F, Whole);
      All_Costs (I) := (Done, F, Stack_Flow.Instructions (I), Whole);
   end Settle;

   --  Tasks -----------------------------------------------------------------------------------------------------------

   --  A task's stack holds more than its body needs: the body is called by the runtime's Task_Wrapper, and on Thumb an
   --  interrupt or a change of tasks saves eight registers on the stack of the task that runs, and one word more where the
   --  stack pointer is no multiple of 8. RISC-V does not do that, and the runtime saves them on the stack of the interrupt
   --  handlers, which they have for themselves on both.
   function Saved return Natural is (if Program_Image."=" (Program_Image.Processor, Program_Image.Thumb) then 36 else 0);

   function Find_Subprogram (Name : String) return Integer is
   begin
      for I in 0 .. Program_Image.Subprograms.Last_Index loop
         if Plain (To_String (Program_Image.Subprograms (I).Name)) = Name then
            return I;
         end if;
      end loop;
      return None;
   end Find_Subprogram;

   --  What the stack of a task with this body has to hold
   function Needs (Wrapper, Task_Body : Natural) return Bounds is
      F       : Stack_Flow.Result renames All_Costs (Wrapper).Flow;
      Unknown : Natural := 0;
   begin
      return Whole : Bounds do
         --  The wrapper finds the body by its address. If the program sets a handler for tasks that end, there is a
         --  second call like this, and nothing is known about that one.
         Gather (Wrapper, F, Whole, For_Unknown => Task_Body);
         for C of F.Calls loop
            Unknown := Unknown + Boolean'Pos (not C.Known);
         end loop;
         for B of Whole loop
            if Unknown > 1 and then B.Why (Calls) = None then
               B.Why (Calls) := Wrapper;
            end if;
            B.Total := B.Total + Saved;
         end loop;
      end return;
   end Needs;

   --  Whether a stack of Size bytes is enough, also when a check fails. "no" also holds for a lower bound that is
   --  beyond it.
   function Fits (Whole : Bounds; Size : Natural) return String is
     (if Whole (Usual).Total > Size then "no"
      elsif Whole (Failing).Total > Size then "failing"
      elsif (for some B of Whole => (for some W of B.Why => W /= None)) then "unknown" else "yes");

   function At_Least (B : Bound) return Boolean
     is (B.Why (Recursion) = None and then (for some W of B.Why => W /= None));

   function Told (B : Bound) return JSON.Value              --  a total without a limit is null
     is (if B.Why (Recursion) /= None then JSON.Null_Value else JSON."+" (B.Total));

   function Explained (B : Bound) return JSON.Value is
      Why : constant JSON.Value := JSON.New_Array;
   begin
      for W in Reasons loop
         if B.Why (W) /= None then
            declare
               O : constant JSON.Value := JSON.New_Object;
            begin
               O.Set ("what", To_Lower (W'Image));
               O.Set ("at", B.Why (W));
               Why.Append (O);
            end;
         end if;
      end loop;
      return Why;
   end Explained;

   --  { total, atLeast, why, failing } for the stack of a task
   function Described (Whole : Bounds) return JSON.Value is
      function One (B : Bound) return JSON.Value is
         R : constant JSON.Value := JSON.New_Object;
      begin
         R.Set ("total", Told (B));
         R.Set ("atLeast", At_Least (B));
         R.Set ("why", Explained (B));
         return R;
      end One;
      R : constant JSON.Value := One (Whole (Usual));
   begin
      if Whole (Usual).Total /= Whole (Failing).Total or else Whole (Usual).Why /= Whole (Failing).Why then
         R.Set ("failing", One (Whole (Failing)));
      end if;
      return R;
   end Described;

   function Analyse (Args : JSON.Value; Data_Bytes : Bridge.Bytes) return JSON.Value is
      Answer, Subprograms, Declared, Files : JSON.Value;

      --  One element of "subprograms", without files and units
      function Describe (I : Natural) return JSON.Value is
         C     : Cost renames All_Costs (I);
         P     : Program_Image.Subprogram renames Program_Image.Subprograms (I);
         R     : constant JSON.Value := JSON.New_Object;
         Callees : constant JSON.Value := JSON.New_Array;
         Seen  : array (0 .. Program_Image.Subprograms.Last_Index) of Boolean := [others => False];

         --  total, atLeast, path and why
         procedure Tell (Into : JSON.Value; V : Views) is
            B    : Bound renames C.Whole (V);
            Path : constant JSON.Value := JSON.New_Array;
            Next : Integer := I;
         begin
            Into.Set ("total", Told (B));
            Into.Set ("atLeast", At_Least (B));
            Seen := [others => False];
            while Next /= None loop
               Path.Append (JSON."+" (Next));
               exit when Seen (Next);                       --  round the circle once
               Seen (Next) := True;
               Next := All_Costs (Next).Whole (V).Deepest;
            end loop;
            Into.Set ("path", Path);
            Into.Set ("why", Explained (B));
         end Tell;

         Worse : JSON.Value;
      begin
         R.Set ("name", To_String (P.Name));
         R.Set ("title", Title (To_String (P.Name)));
         R.Set ("address", JSON.To_Value (JSON.Number (P.Address)));
         R.Set ("size", P.Size);
         R.Set ("instructions", C.Instructions);
         R.Set ("stack", C.Flow.Frame + Lead);
         R.Set ("dynamic", C.Flow.Dynamic);
         for X of C.Flow.Calls loop
            if X.Known then
               declare
                  Callee : constant Integer := Program_Image.Entry_At (X.Target);
               begin
                  if Callee /= None and then not Seen (Callee) then
                     Seen (Callee) := True;
                     Callees.Append (JSON."+" (Callee));
                  end if;
               end;
            end if;
         end loop;
         R.Set ("calls", Callees);
         Tell (R, Usual);
         if C.Whole (Usual).Total /= C.Whole (Failing).Total or else C.Whole (Usual).Why /= C.Whole (Failing).Why then
            Worse := JSON.New_Object;
            Tell (Worse, Failing);
            R.Set ("failing", Worse);
         end if;
         return R;
      end Describe;

      --  Fills Subprograms, and Files with the names of the files they have code from
      procedure Describe_All is
         Units : constant JSON.Value := (if Args.Get ("units").Is_Null then JSON.New_Array else Args.Get ("units"));

         --  For each subprogram: indices in Files, and in Units
         type Lists is array (0 .. Program_Image.Subprograms.Last_Index) of JSON.Value;
         From_Files, From_Units : Lists;

         --  For each entity: the index of its file, and of the unit it has its name from, or None
         type Numbers is array (1 .. Debug_Lines.Entities.Last_Index) of Integer;
         File_Of, Unit_Of : Numbers := [others => None];

         function File_Number (Name : String) return Integer is
         begin
            if Name = "" then
               return None;
            end if;
            for I in 1 .. Files.Length loop
               if Files.Item (I).Str = Name then
                  return I - 1;
               end if;
            end loop;
            Files.Append (JSON."+" (Name));
            return Files.Length - 1;
         end File_Number;

         --  The unit with the longest name that Name begins with: a child before its parent
         function Unit_Number (Name : String) return Integer is
            Best    : Integer := None;
            Longest : Natural := 0;
         begin
            for I in 1 .. Units.Length loop
               declare
                  Start : constant String := Units.Item (I).Str & ".";
               begin
                  if Start'Length > Longest and then Name'Length > Start'Length
                    and then Name (Name'First .. Name'First + Start'Length - 1) = Start then
                     Best := I - 1;
                     Longest := Start'Length;
                  end if;
               end;
            end loop;
            return Best;
         end Unit_Number;

         procedure Include (List : JSON.Value; N : Integer) is
         begin
            if N /= None and then not (for some I in 1 .. List.Length => List.Item (I).Int = N) then
               List.Append (JSON."+" (N));
            end if;
         end Include;

         --  Entity E has code in the subprogram that starts at Address.
         procedure Note_Origin (E : Positive; Address : Program_Image.Word) is
            S : constant Integer := Program_Image.Starting
              (if Program_Image."=" (Program_Image.Processor, Program_Image.Thumb) then Address and not 1 else Address);
         begin
            if S /= None then
               Include (From_Files (S), File_Of (E));
               Include (From_Units (S), Unit_Of (E));
            end if;
         end Note_Origin;
      begin
         for S in Lists'Range loop
            From_Files (S) := JSON.New_Array;
            From_Units (S) := JSON.New_Array;
         end loop;
         for E in Numbers'Range loop
            File_Of (E) := File_Number (To_String (Debug_Lines.Entities (E).File));
            Unit_Of (E) := Unit_Number (Expanded (To_String (Debug_Lines.Entities (E).Name)));
         end loop;
         for E in Numbers'Range loop
            if Debug_Lines.Entities (E).Placed then
               Note_Origin (E, Debug_Lines.Entities (E).Address);
            end if;
         end loop;
         for C of Debug_Lines.Copies loop
            Note_Origin (C.What, C.Into);
         end loop;
         for S in Lists'Range loop
            Subprograms.Append (Describe (S));
            Subprograms.Item (S + 1).Set ("files", From_Files (S));
            Subprograms.Item (S + 1).Set ("units", From_Units (S));
         end loop;
      end Describe_All;

      --  A declaration of the project, and what became of it: one element of "declared"
      function Find (D : JSON.Value) return JSON.Value is
         R        : constant JSON.Value := JSON.New_Object;
         Own      : constant JSON.Value := JSON.New_Array;
         Into     : constant JSON.Value := JSON.New_Array;
         Inlined  : Boolean := False;
         Name     : constant String := D.Str ("name");
         Spots    : constant JSON.Value := D.Get ("places");
         Seen     : array (0 .. Program_Image.Subprograms.Last_Index) of Boolean := [others => False];
         Unlocked : Boolean := False;
         Deepest  : Integer := None;                        --  the code of a task, the one with the greatest need

         --  Whether a place in the source is within the declaration D
         function Is_Here (File : String; Line : Natural) return Boolean is
           (for some I in 1 .. Spots.Length => Spots.Item (I).Str ("file") = File
            and then Line in Spots.Item (I).Int ("first") .. Spots.Item (I).Int ("last"));

         --  Whether an entry of the debug information is about the declaration D: by its place, for an instance
         --  by its name
         function Is_About (E : Debug_Lines.Entity) return Boolean is
            Full : constant String := To_String (E.Name);
            Bare : constant String := Without_Blocks (Plain (Full));
         begin
            if Index (Full, "___") > 0 or else Bare'Length = 0 then
               return False;                                --  made by the compiler
            elsif D.Bool ("instance") then                  --  its code stands at the generic's place
               return Expanded (Full) = Name;
            end if;
            --  Barriers of entries, and what comes with a type declared there, are not the subprogram.
            return Is_Here (To_String (E.File), E.Line)
              and then not (Index (Bare, "_B", Ada.Strings.Backward) > 0 and then Bare (Bare'Last) = 's'
                            and then Without_Ending (Bare) = Bare)
              and then (Bare'Length < 3
                        or else Bare (Bare'Last - 1 .. Bare'Last) not in "IP" | "TF" | "TV" | "DI" | "SR" | "SW");
         end Is_About;

         --  What the package header says about "task"
         function Tasking return JSON.Value is
            Wrapper : constant Integer := Find_Subprogram ("system__tasking__restricted__stages__task_wrapper");
            Whole   : Bounds;
            Stacks  : constant JSON.Value := JSON.New_Array;
            R       : JSON.Value;
         begin
            if Wrapper = None or else Deepest = None then
               return JSON.Null_Value;
            end if;
            Whole := Needs (Wrapper, Deepest);
            R := Described (Whole);
            for T of Debug_Lines.Stacks loop
               --  In an instance, the place is the generic's, and only a task without a type can be told by its name.
               if (if D.Bool ("instance") then Expanded (To_String (T.Name)) = Name
                   else Is_Here (To_String (T.File), T.Line)) then
                  declare
                     O : constant JSON.Value := JSON.New_Object;
                  begin
                     O.Set ("name", Task_Title (To_String (T.Name)));
                     O.Set ("count", T.Count);
                     O.Set ("size", T.Size);
                     O.Set ("address", JSON.To_Value (JSON.Number (T.Address)));
                     O.Set ("fits", Fits (Whole, T.Size - T.Size mod 8));     --  it starts at a multiple of 8
                     Stacks.Append (O);
                  end;
               end if;
            end loop;
            R.Set ("saved", Saved);
            R.Set ("stacks", Stacks);
            return R;
         end Tasking;

         --  A protected operation exists with and without the lock. Callers use the one with it.
         function Without_Lock (E : Debug_Lines.Entity) return Boolean is
            Bare : constant String := To_String (E.Name);
         begin
            return Bare'Length > 1 and then Bare (Bare'Last) = 'N'
              and then (for some X of Debug_Lines.Entities => X.Placed
                        and then To_String (X.Name) = Bare (Bare'First .. Bare'Last - 1) & "P");
         end Without_Lock;
      begin
         for I in 1 .. Debug_Lines.Entities.Last_Index loop
            declare
               E : Debug_Lines.Entity renames Debug_Lines.Entities (I);
               S : Integer;
            begin
               if Is_About (E) then
                  Unlocked := Without_Lock (E);
                  S := (if E.Placed
                        then Program_Image.Starting (if Program_Image."=" (Program_Image.Processor, Program_Image.Thumb)
                                                     then E.Address and not 1 else E.Address) else None);
                  if S /= None and then not Seen (S) and then not Unlocked then
                     Seen (S) := True;
                     Own.Append (JSON."+" (S));
                     if Deepest = None
                       or else All_Costs (S).Whole (Failing).Total > All_Costs (Deepest).Whole (Failing).Total then
                        Deepest := S;
                     end if;
                  end if;
                  if E.Inlined and then not Unlocked then
                     Inlined := True;
                     for C of Debug_Lines.Copies loop
                        S := Program_Image.Starting (if Program_Image."=" (Program_Image.Processor, Program_Image.Thumb)
                                                     then C.Into and not 1 else C.Into);
                        if C.What = I and then S /= None then
                           Into.Append (JSON."+" (S));
                        end if;
                     end loop;
                  end if;
               end if;
            end;
         end loop;
         R.Set ("own", Own);
         R.Set ("inlined", Inlined);
         R.Set ("into", Into);
         if D.Bool ("task") then
            R.Set ("task", Tasking);
         end if;
         return R;
      end Find;

      procedure Clear is
      begin
         Program_Image.Unload;
         Debug_Lines.Unload;
         All_Costs.Clear;
      end Clear;
   begin
      Program_Image.Load (Data_Bytes);
      Debug_Lines.Load;
      for I in 0 .. Program_Image.Subprograms.Last_Index loop
         All_Costs.Append (Cost'(others => <>));
      end loop;
      for I in 0 .. Program_Image.Subprograms.Last_Index loop
         if All_Costs (I).Phase = Untouched then
            Settle (I);
         end if;
      end loop;
      Answer := JSON.New_Object;
      Subprograms := JSON.New_Array;
      Declared := JSON.New_Array;
      Files := JSON.New_Array;
      Describe_All;
      if not Args.Get ("declared").Is_Null then
         for I in 1 .. Args.Get ("declared").Length loop
            Declared.Append (Find (Args.Get ("declared").Item (I)));
         end loop;
      end if;
      --  The start procedure's stack also serves the elaboration; "main" is the binder's procedure for both.
      if Args.Int ("room") > 0 and then Find_Subprogram ("system__tasking__restricted__stages__task_wrapper") /= None
        and then Find_Subprogram ("main") /= None then
         declare
            Whole : Bounds := All_Costs (Find_Subprogram ("main")).Whole;
            Start : JSON.Value;
         begin
            for B of Whole loop
               B.Total := B.Total + Saved;
            end loop;
            Start := Described (Whole);
            Start.Set ("saved", Saved);
            Start.Set ("fits", Fits (Whole, Args.Int ("room")));
            Answer.Set ("start", Start);
         end;
      end if;
      Answer.Set ("subprograms", Subprograms);
      Answer.Set ("declared", Declared);
      Answer.Set ("files", Files);
      Clear;
      return Answer;
   exception
      when others =>
         Clear;
         raise;
   end Analyse;

   --  As_Text: for the call text, else for disassemble
   function Disassemble (Args : JSON.Value; Data : Bridge.Bytes; As_Text : Boolean) return JSON.Value is
      Specs : constant JSON.Value := Args.Get ("specs");
      R     : JSON.Value;

      procedure Clear is
      begin
         Program_Image.Unload;
         Debug_Lines.Unload;
         Chip_Registers.Clear;
      end Clear;
   begin
      Program_Image.Load (Data);
      Debug_Lines.Load (Lines => True);
      if not Specs.Is_Null then
         for I in 1 .. Specs.Length loop
            Chip_Registers.Add (Specs.Item (I).Str);
         end loop;
      end if;
      R :=
        Listings.Describe
          (Program_Image.Word (Args.Get ("first").Num), Program_Image.Word (Args.Get ("last").Num), Args.Str ("title"));
      Clear;
      if As_Text then
         return
           JSON."+"
             (Printouts.Image
                (R, Args.Str ("title"), Args.Str ("board"), Args.Int ("size"), Args.Get ("first").Num, Args.Get ("sources")));
      end if;
      return R;
   exception
      when others =>
         Clear;
         raise;
   end Disassemble;

   --  Instructions without a program around them: one line for each, "2 name operands" with its length in bytes
   function Decode (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
      Kind    : constant Program_Image.Processors := Program_Image.Processors'Value (Long_Texts.Start (Args.Str ("processor")));
      Address : Program_Image.Word := Program_Image.Word (Args.Get ("address").Num);
      Lines   : Unbounded_String;
      P       : Natural := Data'First;

      function Half_At (Q : Natural) return Program_Image.Half is
        (if Q < Data'Last then Program_Image.Half (Data (Q)) + 256 * Program_Image.Half (Data (Q + 1)) else 0);
   begin
      while P < Data'Last loop
         declare
            I : constant Decoder.Instruction := Decoder.Decode (Kind, Address, Half_At (P), Half_At (P + 2));
         begin
            Append (Lines, (if I.Length = 2 then "2 " else "4 ") & I.Name & " " & I.Operands & ASCII.LF);
            P := P + I.Length;
            Address := Address + Program_Image.Word (I.Length);
         end;
      end loop;
      Bridge.Answer (Bridge.To_Bytes (To_String (Lines)));
      return JSON.Null_Value;
   end Decode;

   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
   begin
      if Name = "analyse" then
         return Analyse (Args, Data);
      elsif Name = "disassemble" then
         return Disassemble (Args, Data, As_Text => False);
      elsif Name = "text" then
         return Disassemble (Args, Data, As_Text => True);
      elsif Name = "decode" then
         return Decode (Args, Data);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Bridge.Handler := Handle'Access;
end Costs;
