--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Handling;
with Ada.Containers.Vectors;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Bridge;
with Stack_Flow;
with Program_Image;
with Debug_Lines;
with JSON;

package body Costs is

   use Ada.Characters.Handling, Ada.Strings.Fixed, Ada.Strings.Unbounded;
   use type Program_Image.Word;

   None : Integer renames Program_Image.None;

   --  Why a total has no limit (Recursion) or is only a lower bound; the names go to the page in lower case.
   type Reasons is (Recursion, Data, Calls, Stack);
   type Places is array (Reasons) of Integer;               --  the subprogram each reason comes from, or None
   type Phases is (Untouched, Open, Done);                  --  see Settle

   --  With and without calls to the handler that ends the program when a check fails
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

   --  The encoding of names is described in exp_dbug.ads of GNAT's sources. Capitals only come from the compiler, so
   --  what it added can be told from names in the source, which are in lower case.

   --  Names -----------------------------------------------------------------------------------------------------------

   --  What GNAT and LLVM append: .123 and .llvm.123 for local copies, __2 for the second of the same name
   function Plain (Name : String) return String is
      Last : Natural := Index (Name, ".");
   begin
      Last := (if Last > Name'First then Last - 1 else Name'Last);
      declare
         I : Natural := Last;
      begin
         while I > Name'First and then Is_Digit (Name (I)) loop
            I := I - 1;
         end loop;
         if I < Last and then I - 2 >= Name'First and then Name (I - 1 .. I) = "__" then
            Last := I - 2;
         end if;
      end;
      return Name (Name'First .. Last);
   end Plain;

   --  Blocks have names like B_2, which nobody wrote; library-level procedures start with _ada_.
   function Without_Blocks (Name : String) return String is
      At_Block : Natural := Index (Name, "__B_");
      Past     : Natural;
   begin
      if Name'Length > 5 and then Name (Name'First .. Name'First + 4) = "_ada_" then
         return Without_Blocks (Name (Name'First + 5 .. Name'Last));
      end if;
      if At_Block > 0 then
         Past := At_Block + 4;
         while Past <= Name'Last and then Is_Digit (Name (Past)) loop
            Past := Past + 1;
         end loop;
         At_Block := At_Block - 1;
         return Name (Name'First .. At_Block) & Without_Blocks (Name (Past .. Name'Last));
      end if;
      return Name;
   end Without_Blocks;

   type Operator is record
      Code, Sign : Unbounded_String;
   end record;
   function "+" (S : String) return Unbounded_String renames To_Unbounded_String;
   Operators : constant array (1 .. 19) of Operator :=
     [(+"Oabs", +"abs"), (+"Oand", +"and"), (+"Omod", +"mod"), (+"Onot", +"not"), (+"Oor", +"or"), (+"Orem", +"rem"),
      (+"Oxor", +"xor"),
      (+"Oeq", +"="), (+"One", +"/="), (+"Olt", +"<"), (+"Ole", +"<="), (+"Ogt", +">"), (+"Oge", +">="),
      (+"Oadd", +"+"), (+"Osubtract", +"-"), (+"Oconcat", +"&"), (+"Omultiply", +"*"), (+"Odivide", +"/"),
      (+"Oexpon", +"**")];

   --  Bodies of tasks end in TKB; protected operations in P with the lock and N without it; entry bodies in _E and a
   --  number and s
   function Without_Ending (Name : String) return String is
      At_Entry : constant Natural := Index (Name, "_E", Ada.Strings.Backward);
   begin
      if Name'Length > 3 and then Name (Name'Last - 2 .. Name'Last) = "TKB" then
         return Name (Name'First .. Name'Last - 3);
      elsif Name'Length > 1 and then Name (Name'Last) in 'N' | 'P'
        and then (Is_Lower (Name (Name'Last - 1)) or else Is_Digit (Name (Name'Last - 1))) then
         return Name (Name'First .. Name'Last - 1);
      elsif At_Entry > Name'First and then Name (Name'Last) = 's'
        and then (for all C of Name (At_Entry + 2 .. Name'Last - 1) => Is_Digit (C)) then
         return Name (Name'First .. At_Entry - 1);
      end if;
      return Name;
   end Without_Ending;

   --  "climate.start" for climate__start__2, as the page writes the names it declared
   function Expanded (Name : String) return String is
      S     : constant String := Without_Ending (Without_Blocks (Plain (Name)));
      R     : Unbounded_String;
      First : Natural := S'First;
      procedure Add (Part : String) is
      begin
         if Length (R) > 0 then
            Append (R, ".");
         end if;
         for O of Operators loop
            if To_String (O.Code) = Part then
               Append (R, """" & O.Sign & """");
               return;
            end if;
         end loop;
         Append (R, Part);
      end Add;
   begin
      for I in S'First + 1 .. S'Last - 2 loop
         if S (I .. I + 1) = "__" and then I > First then
            Add (S (First .. I - 1));
            First := I + 2;
         end if;
      end loop;
      Add (S (First .. S'Last));
      return To_String (R);
   end Expanded;

   --  The same for people. Names that did not come from Ada stay as they are.
   function Title (Name : String) return String is
      S : String := (if Name = "__gnat_last_chance_handler" then "Last_Chance_Handler"
                     elsif Name'Length > 0 and then Name (Name'First) = '_' and then Without_Blocks (Name) = Name
                     then Name
                     else Expanded (Name));
   begin
      if S'Length = 0 or else S (S'First) = '_' then
         return S;
      end if;
      for I in S'Range loop
         if I = S'First or else S (I - 1) in '.' | '_' then
            S (I) := To_Upper (S (I));
         end if;
      end loop;
      return S;
   end Title;

   --  Stack -----------------------------------------------------------------------------------------------------------

   --  the return address: AVR's call pushes it, Thumb's leaves it in a register
   function Lead return Natural is (if Program_Image."=" (Program_Image.Processor, Program_Image.AVR) then 2 else 0);

   function Ends_Program (I : Natural) return Boolean
     is (To_String (Program_Image.Subprograms (I).Name) = "__gnat_last_chance_handler");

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

   --  Works out the costs of subprogram I, after those of all it calls: depth first through the calls. A subprogram is
   --  Open from the start of its own Settle to the end, so a call to one that is Open closes a circle, which is
   --  recursion. Every member of the circle gets this reason: one of its callees in the circle is either Open, or Done
   --  and has it. A total is the greatest of the frame and, over all calls, the depth at the call plus that of
   --  the callee.
   procedure Settle (I : Natural) is
      F     : constant Stack_Flow.Result := Stack_Flow.Follow (I);
      Whole : Bounds := [others => (Total => F.Followed, others => <>)];
   begin
      while All_Costs.Last_Index < I loop
         All_Costs.Append (Cost'(others => <>));
      end loop;
      All_Costs (I).Phase := Open;
      for B of Whole loop
         if F.Dynamic or else F.Dynamic_Later then
            B.Why (Data) := I;
         end if;
         if F.Replaced then
            B.Why (Stack) := I;
         end if;
      end loop;
      for C of F.Calls loop
         declare
            Callee : constant Integer := (if C.Known then Program_Image.Entry_At (C.Target) else None);
         begin
            --  Entry_At may have added a subprogram that has no element in All_Costs yet; Settle appends it.
            if Callee /= None and then (Callee > All_Costs.Last_Index or else All_Costs (Callee).Phase = Untouched) then
               Settle (Callee);
            end if;
            for V in Views loop
               if Callee = None then
                  if Whole (V).Why (Calls) = None then
                     Whole (V).Why (Calls) := I;
                  end if;
               elsif V = Usual and then Ends_Program (Callee) then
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
      All_Costs (I) := (Done, F, Stack_Flow.Instructions (I), Whole);
   end Settle;

   function Analyse (Args : JSON.Value; Data_Bytes : Bridge.Bytes) return JSON.Value is
      Answer, Subprograms, Declared : JSON.Value;

      --  One element of "subprograms"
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
            Why  : constant JSON.Value := JSON.New_Array;
            Next : Integer := I;
         begin
            if B.Why (Recursion) /= None then
               Into.Set ("total", JSON.Null_Value);
            else
               Into.Set ("total", B.Total);
            end if;
            Into.Set ("atLeast", B.Why (Recursion) = None and then (for some W of B.Why => W /= None));
            Seen := [others => False];
            while Next /= None loop
               Path.Append (JSON."+" (Next));
               exit when Seen (Next);                       --  round the circle once
               Seen (Next) := True;
               Next := All_Costs (Next).Whole (V).Deepest;
            end loop;
            Into.Set ("path", Path);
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
            Into.Set ("why", Why);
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

         --  Whether an entry of the debug information is about the declaration D: by its place, for an instance
         --  by its name
         function Fits (E : Debug_Lines.Entity) return Boolean is
            Full : constant String := To_String (E.Name);
            Bare : constant String := Without_Blocks (Plain (Full));
         begin
            if Index (Full, "___") > 0 or else Bare'Length = 0 then
               return False;                                --  made by the compiler
            elsif D.Bool ("instance") then                  --  its code stands at the generic's place
               return Expanded (Full) = Name;
            end if;
            for I in 1 .. Spots.Length loop
               if Spots.Item (I).Str ("file") = To_String (E.File)
                 and then E.Line in Spots.Item (I).Int ("first") .. Spots.Item (I).Int ("last") then
                  --  Barriers of entries, and what comes with a type declared there, are not the subprogram.
                  return not (Index (Bare, "_B", Ada.Strings.Backward) > 0 and then Bare (Bare'Last) = 's'
                              and then Without_Ending (Bare) = Bare)
                    and then (Bare'Length < 3
                              or else Bare (Bare'Last - 1 .. Bare'Last) not in "IP" | "TF" | "TV" | "DI" | "SR" | "SW");
               end if;
            end loop;
            return False;
         end Fits;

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
               if Fits (E) then
                  Unlocked := Without_Lock (E);
                  S := (if E.Placed
                        then Program_Image.Starting (if Program_Image."=" (Program_Image.Processor, Program_Image.Thumb)
                                                     then E.Address and not 1 else E.Address) else None);
                  if S /= None and then not Seen (S) and then not Unlocked then
                     Seen (S) := True;
                     Own.Append (JSON."+" (S));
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
      for I in 0 .. Program_Image.Subprograms.Last_Index loop
         Subprograms.Append (Describe (I));
      end loop;
      if not Args.Get ("declared").Is_Null then
         for I in 1 .. Args.Get ("declared").Length loop
            Declared.Append (Find (Args.Get ("declared").Item (I)));
         end loop;
      end if;
      Answer.Set ("subprograms", Subprograms);
      Answer.Set ("declared", Declared);
      Clear;
      return Answer;
   exception
      when others =>
         Clear;
         raise;
   end Analyse;

   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
   begin
      if Name = "analyse" then
         return Analyse (Args, Data);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Bridge.Handler := Handle'Access;
end Costs;
