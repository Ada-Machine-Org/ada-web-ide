--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Long_Texts;

package body Ada_Names is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Ada.Characters.Handling, Ada.Strings.Fixed, Ada.Strings.Unbounded;

   --  The encoding of names is described in exp_dbug.ads of GNAT's sources. Capitals only come from the compiler, so
   --  what it added can be told from names in the source, which are in lower case.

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

   --  Bodies of tasks end in TKB, those of task types in TB; protected operations in P with the lock and N without it;
   --  entry bodies in _E and a number and s
   function Without_Ending (Name : String) return String is
      At_Entry : constant Natural := Index (Name, "_E", Ada.Strings.Backward);
   begin
      if Name'Length > 3 and then Name (Name'Last - 2 .. Name'Last) = "TKB" then
         return Name (Name'First .. Name'Last - 3);
      elsif Name'Length > 2 and then Name (Name'Last - 1 .. Name'Last) = "TB" then
         return Name (Name'First .. Name'Last - 2);
      elsif Name'Length > 1 and then Name (Name'Last) in 'N' | 'P'
        and then (Is_Lower (Name (Name'Last - 1)) or else Is_Digit (Name (Name'Last - 1))) then
         return Name (Name'First .. Name'Last - 1);
      elsif At_Entry > Name'First and then Name (Name'Last) = 's'
        and then (for all C of Name (At_Entry + 2 .. Name'Last - 1) => Is_Digit (C)) then
         return Name (Name'First .. At_Entry - 1);
      end if;
      return Name;
   end Without_Ending;

   --  What stands in the body of a package ends with X, and with n and b for further levels. Names have no capitals.
   function Without_Mark (Name : String) return String is
      Last : Natural := Name'Last;
   begin
      while Last > Name'First and then Name (Last) in 'b' | 'n' loop
         Last := Last - 1;
      end loop;
      return (if Last > Name'First and then Name (Last) = 'X' then Name (Name'First .. Last - 1) else Name);
   end Without_Mark;

   --  "climate.start" for climate__start__2, as the page writes the names it declared
   function Expanded (Name : String) return String is
      S     : constant String := Without_Ending (Without_Blocks (Plain (Without_Mark (Name))));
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
      function Words return String is
        (if Name = "__gnat_last_chance_handler" then "Last_Chance_Handler"
         elsif Name'Length > 0 and then Name (Name'First) = '_' and then Without_Blocks (Name) = Name then Name
         else Expanded (Name));
      S : String := Words;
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

   --  The same for the name of a Task_Stack: "Jobs.D.One" for jobs__d.one
   function Task_Title (Name : String) return String is
      Dot : constant Natural := Index (Name, ".");
      function Ending return String is (if Dot = 0 then "" else Name (Dot .. Name'Last));
      S   : String := Ending;
   begin
      if Dot = 0 then
         return Title (Name);
      end if;
      for I in S'First + 1 .. S'Last loop
         if S (I - 1) in '.' | '_' then
            S (I) := To_Upper (S (I));
         end if;
      end loop;
      return Title (Name (Name'First .. Dot - 1)) & S;
   end Task_Title;

end Ada_Names;
