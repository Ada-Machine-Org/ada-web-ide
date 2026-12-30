--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Growing;
with JSON;
use JSON;
with Names;
with Numerals;
with Output;
use Output;
with Project_Calls;
with Subprogram_Keys;
with Units;
use Units;
with Worlds;
use Worlds;

package body World_Calls is

   package World_Lists is new Growing (World_Access);
   All_Worlds : World_Lists.List;  --  by number; free ones are null and used again; 0 is no number

   function Is_Call (Name : String) return Boolean is
     (Name
        in "unit" | "text" | "world" | "pairs" | "drop" | "resolve" | "name" | "visible" | "members" | "follow" | "type" | "lookup" | "withed"
           | "keys" | "declared");

   --  The page writes it: beyond 2**53 that is not what 'Image does
   procedure Put (N : Numerals.Number) is
      type Halves is array (1 .. 2) of Integer;
      H : Halves with Import, Address => N'Address;
   begin
      Put (H (1));
      Put (H (2));
   end Put;

   procedure Put (R : Ref) is
   begin
      Put (if R.U = null then 0 else R.U.Slot);
      Put (R.S);
   end Put;

   --  A segment of Found
   procedure Put (S : Segment) is
   begin
      Put (S.Last - S.First);
      for I in S.First .. S.Last - 1 loop
         Put (Found.Data (I));
      end loop;
   end Put;

   procedure Put (L : Unit_Lists.List) is
   begin
      Put (L.Count);
      for I in 0 .. L.Count - 1 loop
         Put (L.Data (I).Slot);
      end loop;
   end Put;

   --  How many, and which
   procedure Put (M : Meanings) is
      --  The number is only known at the end, so it is written over the 0 that is put first.
      At_Count : constant Natural := Numbers.Count;
      R        : Ref := M.First;
   begin
      Put (0);
      while R /= Nothing loop
         Put (R);
         Numbers.Data (At_Count) := Numbers.Data (At_Count) + 1;
         exit when not M.Is_All or else R.U.D.Symbols.Data (R.S).Next_Same = Units.None;
         R.S := R.U.D.Symbols.Data (R.S).Next_Same;
      end loop;
   end Put;

   function Keep (W : World_Access) return Positive is
      N : Positive := 1;
   begin
      while N < All_Worlds.Count and then All_Worlds.Data (N) /= null loop
         N := N + 1;
      end loop;
      while All_Worlds.Count <= N loop
         World_Lists.Append (All_Worlds, null);
      end loop;
      All_Worlds.Data (N) := W;
      return N;
   end Keep;

   procedure Put_Pairs (W : World) is
   begin
      Put (W.Specs);
      Put (W.Bodies);
      for I in 0 .. W.Links.Count - 1 loop
         Put (W.Links.Data (I).Declaration);
         Put (W.Links.Data (I).Completion);
         Put (Boolean'Pos (W.Links.Data (I).Is_Both));
      end loop;
   end Put_Pairs;

   function New_World (Slots : JSON.Value) return Positive is
      W : constant World_Access := New_World;
   begin
      for I in 1 .. Slots.Length loop
         Unit_Lists.Append (W.Units, In_Slot (Slots.Item (I).Int));
      end loop;
      Pair (W.all);
      Put_Pairs (W.all);
      return Keep (W);
   end New_World;

   --  Never null: Constraint_Error if no world has this number
   function World_Of (N : Integer) return World_Access is
   begin
      if N not in 1 .. All_Worlds.Count - 1 or else All_Worlds.Data (N) = null then
         raise Constraint_Error with "no world" & N'Image;
      end if;
      return All_Worlds.Data (N);
   end World_Of;

   --  The page may drop a text before the world that holds it: freeing a world does not look at its texts.
   procedure Drop (Texts, Numbers, Analyses : JSON.Value) is
   begin
      for I in 1 .. Analyses.Length loop
         Project_Calls.Drop (Analyses.Item (I).Int);
      end loop;
      for I in 1 .. Numbers.Length loop
         Free (All_Worlds.Data (Numbers.Item (I).Int));
      end loop;
      for I in 1 .. Texts.Length loop
         Units.Drop (Texts.Item (I).Int);
      end loop;
   end Drop;

   --  Numbers: what each name means; the tokens that are known; what may have been
   --  meant in each problem. Result: [from, token, code, message, unit name] for each
   --  problem
   function Resolve (W : in out World; U : Unit_Access; Absent : JSON.Value) return JSON.Value is
      List : constant JSON.Value := New_Array;
   begin
      if not Absent.Is_Null then
         W.Absent_Units.Count := 0;
      end if;
      for I in 1 .. Absent.Length loop
         Name_Lists.Append (W.Absent_Units, Names.Name_Of (Absent.Item (I).Str));
      end loop;
      Resolve (W, U);
      Put (Order.Count);
      for I in 0 .. Order.Count - 1 loop
         Put (Order.Data (I));
         Put (Refs.Data (Order.Data (I)));
      end loop;
      for K in 0 .. Known.Count - 1 loop
         if Known.Data (K) = 1 then
            Put (K);
         end if;
      end loop;
      Put (-1);
      for I in 0 .. Worlds.Problems.Count - 1 loop
         declare
            P   : Problem renames Worlds.Problems.Data (I);
            One : constant JSON.Value := New_Array;
         begin
            One.Append (+P.From);
            One.Append (+P.Tok);
            One.Append (+Codes'Pos (P.Code));
            One.Append (+To_String (P.Message));
            One.Append (+To_String (P.Name));
            List.Append (One);
            Put (P.Owner);
            Put (P.Near);
            if P.Code = Out_Of_Range then
               Put (P.Low);
               Put (P.High);
            end if;
         end;
      end loop;
      return List;
   end Resolve;

   procedure Put_Name (W : in out World; U : Unit_Access; K : Integer; Scope : Integer; Is_Plain : Boolean) is
      R : Name_End;
   begin
      Read_Parts (W, U, K, (if Scope < 0 then U.D.Scope_At.Data (K) else Scope), Is_Plain, R);
      Put (R.Last);
      Put (R.Tok);
      Put (Parts.Count);
      for I in 0 .. Parts.Count - 1 loop
         Put (Parts.Data (I).Tok);
         Put (Parts.Data (I).Means);
         Put (Parts.Data (I).Sym);
         Put (Parts.Data (I).From);
      end loop;
      Put (Skipped.Count);
      for I in 0 .. Skipped.Count - 1 loop
         Put (Skipped.Data (I).Open);
         Put (Skipped.Data (I).Close);
         Put (Skipped.Data (I).Of_What);
      end loop;
   end Put_Name;

   --  All calls that ask a world. Slot 0 is for symbols that belong to no unit, the opaque ones.
   function Ask (W : in out World; Name : String; Args : JSON.Value; Text : String)
      return JSON.Value
   is
      Result : JSON.Value;
      U      : constant Unit_Access := (if Args.Item (2).Int = 0 then null else In_Slot (Args.Item (2).Int));

      function Given return Ref is ((U, Args.Item (3).Int));
      function List return Segment is ((0, Found.Count));
   begin
      if Name = "resolve" then
         Result := Resolve (W, U, Args.Item (3));
      elsif Name = "name" then
         Put_Name (W, U, Args.Item (3).Int, Args.Item (4).Int, Args.Item (5).Bool);
      elsif Name = "visible" then
         Find_Visible (W, U, Args.Item (3).Int);
         Put (List);
      elsif Name = "members" then
         Find_Members (W, Given);
         Put (List);
      elsif Name = "follow" then
         Put (Follow (W, Given));
      elsif Name = "type" then
         Put (Type_Of (W, Given));
      elsif Name = "lookup" then
         Put (Look_Up (W, Names.Name_Of (Args.Item (4).Str), Args.Item (3).Int, U, U));
      elsif Name = "withed" then
         Result := New_Array;
         declare
            S : constant Segment := Withed (W, U);
         begin
            for I in S.First .. S.Last - 1 loop
               Result.Append (+Names.Image (W.Withed_Names.Data (I)));
            end loop;
         end;
      elsif Name = "keys" then
         Result := Subprogram_Keys.Keys (W, Args.Item (3));
      elsif Name = "declared" then
         Result := Subprogram_Keys.Declared (W, Args.Item (3), Args.Item (4), Text);
      end if;
      Put (Unsure.Count);
      for I in 0 .. Unsure.Count - 1 loop
         Put (Unsure.Data (I).U.Slot);
         Put (Unsure.Data (I).K);
      end loop;
      return Result;
   exception
      when others =>
         Drop_Marks (W);
         raise;
   end Ask;

   --  One text for both sides: the module keeps it, and the page gets what is in it.
   function New_Text (Args : JSON.Value; Text : String) return JSON.Value is
      U : constant Unit_Access := New_Unit (Text, Is_Body => Args.Item (1).Bool, Has_Origin => Args.Item (2).Bool);
   begin
      Put (U.Tree);
      Put (U.D);
      return V : constant JSON.Value := New_Array do
         V.Append (+U.Slot);
         V.Append (Output.Problems (U.Tree.Source));
      end return;
   end New_Text;

   function Handle (Name : String; Args : JSON.Value; Text : String) return JSON.Value is
   begin
      Reset;
      if Name = "unit" then
         return +New_Unit (Text, Is_Body => Args.Item (1).Bool, Has_Origin => Args.Item (2).Bool).Slot;
      elsif Name = "world" then
         return +New_World (Args);
      elsif Name = "drop" then
         Drop (Args.Item (1), Args.Item (2), (if Args.Length > 2 then Args.Item (3) else Null_Value));
         return Null_Value;
      elsif Name = "text" then
         return New_Text (Args, Text);
      elsif Name = "pairs" then
         Put_Pairs (World_Of (Args.Item (1).Int).all);
         return Null_Value;
      end if;
      return Ask (World_Of (Args.Item (1).Int).all, Name, Args, Text);
   end Handle;

end World_Calls;
