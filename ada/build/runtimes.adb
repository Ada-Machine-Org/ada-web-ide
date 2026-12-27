--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Handling; use Ada.Characters.Handling;
with Kits;
with Long_Texts;
with Programs;
with Texts;                   use Texts;

package body Runtimes is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use JSON;

   Known : JSON.Value;  --  what Set_Up was given

   procedure Set_Up (Args : JSON.Value) is
   begin
      Known := Args;
   end Set_Up;

   --  The place of a profile among the profiles, from 1 on; 0 if there is none of this name
   function Rank (Profile : String) return Natural is
      List : constant JSON.Value := Known.Get ("profiles");
   begin
      for I in 1 .. List.Length loop
         if List.Item (I).Str = Profile then
            return I;
         end if;
      end loop;
      return 0;
   end Rank;

   function Profile (Rank : Positive) return String is (Known.Get ("profiles").Item (Rank).Str);

   --  Constraint_Error if there is no such target
   function Highest (Target : String) return String is
      List : constant JSON.Value := Known.Get ("targets");
   begin
      for I in 1 .. List.Length loop
         if List.Item (I).Str ("id") = Target then
            return List.Item (I).Str ("max");
         end if;
      end loop;
      raise Constraint_Error with "no target " & Target;
   end Highest;

   --  The kit with which this target gets this runtime, or null
   function Kit_Of (Target, Profile : String) return JSON.Value is
     (if Rank (Profile) > Rank (Highest (Target)) then Null_Value else Kits.Kit_For (Target, Profile));

   --  Null if there are none
   function Facts_Of (Target, Profile : String) return JSON.Value is
      Kit : constant JSON.Value := Kit_Of (Target, Profile);
   begin
      return (if Kit.Is_Null then Null_Value else Known.Get ("facts").Get (Kit.Str));
   end Facts_Of;

   function Works (Facts : JSON.Value; Statement : String) return Boolean is
      Said : constant JSON.Value := Facts.Get ("works").Get (Statement);
   begin
      return Said.Kind = Boolean_Kind and then Said.Bool;
   end Works;

   function State_Of (Args : JSON.Value) return JSON.Value is
      Target  : constant String := Args.Str ("target");
      Profile : constant String := Args.Str ("profile");
      Kit     : constant JSON.Value := Kit_Of (Target, Profile);
   begin
      return R : constant JSON.Value := New_Object do
         R.Set
           ("state",
            (if Rank (Profile) > Rank (Highest (Target)) then "none"
             elsif Kit.Is_Null then "simulated"
             else "built"));
         R.Set ("kit", Kit);
      end return;
   end State_Of;

   function Described (Args : JSON.Value) return JSON.Value is
      Profile  : constant String := Args.Str ("profile");
      List     : constant JSON.Value := New_Array;
      Is_Other : Boolean := False;

      procedure Look (Targets : JSON.Value; Most : Natural) is
      begin
         for I in 1 .. Targets.Length loop
            exit when List.Length = Most;
            if not Facts_Of (Targets.Item (I).Str, Profile).Is_Null then
               List.Append (Targets.Item (I));
            end if;
         end loop;
      end Look;

   begin
      Look (Args.Get ("targets"), Natural'Last);
      if List.Length = 0 then
         Is_Other := True;
         Look (Kits.List ("pico uno esp32c3"), 1);
      end if;
      return R : constant JSON.Value := New_Object do
         R.Set ("list", List);
         R.Set ("other", Is_Other);
      end return;
   end Described;

   function Compared (Args : JSON.Value) return JSON.Value is
      Targets    : constant JSON.Value := Args.Get ("targets");
      Statements : constant JSON.Value := Known.Get ("statements");

      --  Statements that hold for A, but not for B
      function More (A, B : JSON.Value) return JSON.Value is
      begin
         return L : constant JSON.Value := New_Array do
            for I in 1 .. Statements.Length loop
               if Works (A, Statements.Item (I).Str) and then not Works (B, Statements.Item (I).Str) then
                  L.Append (Statements.Item (I));
               end if;
            end loop;
         end return;
      end More;

      --  Packages of A that B does not have
      function Extra (A, B : JSON.Value) return JSON.Value is
         Names : constant JSON.Value := A.Get ("packages");
      begin
         return L : constant JSON.Value := New_Array do
            for I in 1 .. Names.Length loop
               if not Holds (B.Get ("packages"), Names.Item (I).Str) then
                  L.Append (Names.Item (I));
               end if;
            end loop;
         end return;
      end Extra;

   begin
      return List : constant JSON.Value := New_Array do
         for I in 1 .. Targets.Length loop
            declare
               Target : constant String := Targets.Item (I).Str;
               Now    : constant JSON.Value := Facts_Of (Target, Args.Str ("from"));
               Next   : constant JSON.Value := Facts_Of (Target, Args.Str ("to"));
               One    : constant JSON.Value := New_Object;
               Packs  : constant JSON.Value := New_Object;
            begin
               if not Now.Is_Null and then not Next.Is_Null then
                  One.Set ("target", Target);
                  One.Set ("gains", More (Next, Now));
                  One.Set ("loses", More (Now, Next));
                  Packs.Set ("gains", Extra (Next, Now));
                  Packs.Set ("loses", Extra (Now, Next));
                  One.Set ("packs", Packs);
                  One.Set ("from", Kit_Of (Target, Args.Str ("from")));
                  One.Set ("to", Kit_Of (Target, Args.Str ("to")));
                  List.Append (One);
               end if;
            end;
         end loop;
      end return;
   end Compared;

   --------------
   -- Packages --
   --------------

   --  The statements that a list of findings has for a package, or null
   function Of_Package (Findings : JSON.Value; Name : String) return JSON.Value is
   begin
      for I in 1 .. Findings.Length loop
         if Findings.Item (I).Item (1).Str = Name then
            return Findings.Item (I).Item (2);
         end if;
      end loop;
      return Null_Value;
   end Of_Package;

   procedure Add (Findings : JSON.Value; Name : String; Statement : JSON.Value) is
      One : JSON.Value := Of_Package (Findings, Name);
   begin
      if One.Is_Null then
         One := New_Array;
         declare
            Finding : constant JSON.Value := New_Array;
         begin
            Finding.Append (+Name);
            Finding.Append (One);
            Findings.Append (Finding);
         end;
      end if;
      if not Holds (One, Statement.Str) then
         One.Append (Statement);
      end if;
   end Add;

   function Beyond (Problems : JSON.Value) return JSON.Value is
   begin
      return Findings : constant JSON.Value := New_Array do
         for I in 1 .. Problems.Length loop
            if Problems.Item (I).Item (2).Str = "runtime" then
               Add (Findings, Programs.Name_Of_Document (Problems.Item (I).Item (1).Str), Problems.Item (I).Item (3));
            end if;
         end loop;
      end return;
   end Beyond;

   --  The findings of A that are not in B, statement by statement
   function Minus (A, B : JSON.Value) return JSON.Value is
   begin
      return Findings : constant JSON.Value := New_Array do
         for I in 1 .. A.Length loop
            declare
               Name       : constant String := A.Item (I).Item (1).Str;
               Statements : constant JSON.Value := A.Item (I).Item (2);
            begin
               for K in 1 .. Statements.Length loop
                  if not Holds (Of_Package (B, Name), Statements.Item (K).Str) then
                     Add (Findings, Name, Statements.Item (K));
                  end if;
               end loop;
            end;
         end loop;
      end return;
   end Minus;

   function Switched (Args : JSON.Value) return JSON.Value is
      From    : constant String := Args.Str ("from");
      To      : constant String := Args.Str ("to");
      Is_Up   : constant Boolean := Rank (To) > Rank (From);
      Found   : constant JSON.Value := Args.Get ("found");
      Current : constant JSON.Value := Args.Get ("current");
      Unread  : constant JSON.Value := New_Array;
      R       : constant JSON.Value := New_Object;

      Now, Next, Below, Lost : JSON.Value;
   begin
      if Found.Is_Null then
         declare
            Profiles : constant JSON.Value := New_Array;
         begin
            Profiles.Append (+From);
            Profiles.Append (+To);
            if Is_Up then
               Profiles.Append (+Profile (Rank (To) - 1));
            end if;
            R.Set ("analyse", Profiles);
            return R;
         end;
      end if;
      Now := Beyond (Found.Item (1));
      Next := Beyond (Found.Item (2));
      Below := (if Is_Up then Beyond (Found.Item (3)) else Now);
      Lost := (if Is_Up then New_Array else Minus (Next, Now));
      for I in 1 .. Current.Length loop
         if Current.Item (I).Item (2).Str = "syntax" then
            declare
               Name : constant String := Programs.Name_Of_Document (Current.Item (I).Item (1).Str);
            begin
               if not Holds (Unread, Name) then
                  Unread.Append (+Name);
               end if;
            end;
         end if;
      end loop;
      R.Set ("needed", (if Is_Up then Minus (Below, Next) else New_Array));
      R.Set ("lost", Lost);
      R.Set ("lacking", Minus (Next, Lost));
      R.Set
        ("instead",
         (if Is_Up and then Now.Length > 0 and then Below.Length = 0 then +Profile (Rank (To) - 1) else Null_Value));
      R.Set ("unread", Unread);
      return R;
   end Switched;

   function Higher (Args : JSON.Value) return JSON.Value is
      Targets : constant JSON.Value := Args.Get ("targets");
   begin
      for P in Rank (Args.Str ("profile")) + 1 .. Known.Get ("profiles").Length loop
         for I in 1 .. Targets.Length loop
            if Works (Facts_Of (Targets.Item (I).Str, Profile (P)), Args.Str ("statement")) then
               return +Profile (P);
            end if;
         end loop;
      end loop;
      return Null_Value;
   end Higher;

   --------------
   -- Problems --
   --------------

   --  No_Tasking, or No_Dependence of "No_Dependence => Ada.Calendar"
   function First_Word (S : String) return String is
     (if Find (S, " ", S'First) = 0 then S else S (S'First .. Find (S, " ", S'First) - 1));

   --  The restriction in force that has this name, as the list spells it, or null. Case does not count.
   function Restriction (List : JSON.Value; Name : String) return JSON.Value is
   begin
      for I in 1 .. List.Length loop
         if To_Lower (First_Word (List.Item (I).Str)) = To_Lower (Name) then
            return +First_Word (List.Item (I).Str);
         end if;
      end loop;
      return Null_Value;
   end Restriction;

   --  Is it a unit of the language or of GNAT, and no file such as system-xy?
   function Is_Predefined (Rule : String) return Boolean is
      Low : constant String := To_Lower (Rule);

      function Begins_With (Root : String) return Boolean is
        (Is_At (Low, Root, Low'First)
         and then (Low'Length = Root'Length
                   or else (not Is_Word (Low (Low'First + Root'Length)) and then Low (Low'First + Root'Length) /= '-')));
   begin
      return Begins_With ("ada") or else Begins_With ("gnat") or else Begins_With ("interfaces")
        or else Begins_With ("system");
   end Is_Predefined;

   function Behind (Args : JSON.Value) return JSON.Value is
      Statements : constant JSON.Value := Known.Get ("statements");
      Targets    : constant JSON.Value := Args.Get ("targets");
      Rule       : constant String := Args.Str ("rule");
      Chosen     : constant String := Args.Str ("profile");

      function Place (Runtime : String; Id : JSON.Value) return JSON.Value is
      begin
         return R : constant JSON.Value := New_Object do
            R.Set ("runtime", Runtime);
            R.Set ("id", Id);
         end return;
      end Place;

      --  Is Rule among the reasons why a statement does not hold?
      function Is_Reason (Why : JSON.Value) return Boolean is
        (for some I in 1 .. Why.Length => To_Lower (Why.Item (I).Str) = To_Lower (Rule));

   begin
      if Args.Str ("code") = "runtime" then
         return Place (Chosen, Args.Get ("about"));
      elsif Rule = "" then
         return Null_Value;
      end if;
      for I in 1 .. Targets.Length loop
         declare
            Target  : constant String := Targets.Item (I).Str;

            --  The ESP32-C3 gets light for programs without tasks, whatever is chosen.
            Runtime : constant String :=
              Long_Texts.Choice (Kits.Kit_For (Target, Chosen).Is_Null, "light", Chosen);
            Facts   : constant JSON.Value := Facts_Of (Target, Runtime);
         begin
            if not Facts.Is_Null then
               for K in 1 .. Statements.Length loop
                  if Is_Reason (Facts.Get ("works").Get (Statements.Item (K).Str).Get ("why")) then
                     return Place (Runtime, Statements.Item (K));
                  end if;
               end loop;
               if Is_Predefined (Rule) then
                  return Place (Runtime, +"packages");
               elsif not Restriction (Facts.Get ("restrictions"), Rule).Is_Null then
                  return Place (Runtime, +"restrictions");
               end if;
            end if;
         end;
      end loop;
      return Null_Value;
   end Behind;

   function Reasons (Args : JSON.Value) return JSON.Value is
      Why          : constant JSON.Value := Args.Get ("why");
      Restrictions : constant JSON.Value := New_Array;
      Missing      : constant JSON.Value := New_Array;
   begin
      for I in 1 .. Why.Length loop
         if not Is_At (Why.Item (I).Str, "s-", 1) then
            declare
               Named : constant JSON.Value := Restriction (Args.Get ("restrictions"), Why.Item (I).Str);
            begin
               if Named.Is_Null then
                  Missing.Append (Why.Item (I));
               else
                  Restrictions.Append (Named);
               end if;
            end;
         end if;
      end loop;
      return R : constant JSON.Value := New_Object do
         R.Set ("restrictions", Restrictions);
         R.Set ("missing", Missing);
      end return;
   end Reasons;

end Runtimes;
