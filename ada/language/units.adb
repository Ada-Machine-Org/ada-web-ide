--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Deallocation;
with Unicode_Text;

package body Units is

   procedure Free is new Ada.Unchecked_Deallocation (Unit, Unit_Access);

   package Unit_Lists is new Growing (Unit_Access);
   All_Units : Unit_Lists.List;  --  by slot; empty ones are null and used again; 0 is no slot

   --  Links symbols and use clauses to their scopes, and gives names their numbers. The tokens of a use clause learn
   --  where it begins, for Use_At of Worlds.Look_Up.
   --  The lists are built from the last element to the first, each put in front of the others. So they end up in the
   --  order of the text, and what Decls holds in the end is the first symbol of a name.
   procedure Prepare (U : Unit_Access) is
      Symbols : Symbol_Lists.List renames U.D.Symbols;
      Scopes  : Scope_Lists.List renames U.D.Scopes;
   begin
      for K in 0 .. Size (U) - 1 loop
         Name_Lists.Append
           (U.Values, Name_Of (if Kind (U, K) in Text | Char then Image (U, K) else Unicode_Text.Lower (Image (U, K))));
         Flag_Lists.Append (U.Flag, (others => <>));
      end loop;
      for I in 0 .. Symbols.Count - 1 loop
         U.Flag.Data (Symbols.Data (I).Tok).Declared := I;
      end loop;
      for I in reverse 0 .. Symbols.Count - 1 loop
         declare
            S : Symbol renames Symbols.Data (I);
         begin
            --  Values keeps the case of strings and characters, but as a name "AND" is "and". Character literals go the
            --  same way: 'a' and 'A' are one name here, and Worlds looks them up like that.
            S.Lower :=
              (if Kind (U, S.Tok) in Text | Char
               then Name_Of (Unicode_Text.Lower (Image (U, S.Tok)))
               else Value (U, S.Tok));
            if S.Scope /= None then
               S.Next := Scopes.Data (S.Scope).First;
               Scopes.Data (S.Scope).First := I;
               S.Next_Same := First_Of (U, S.Scope, S.Lower);
               S.Is_First := True;
               if S.Next_Same /= None then
                  Symbols.Data (S.Next_Same).Is_First := False;
               end if;

               --  + 1 because 0 is no key
               Maps.Set (U.Decls, Maps.Pair (S.Scope + 1, Natural (S.Lower)), I);
            end if;
         end;
      end loop;
      for I in reverse 0 .. U.D.Uses.Count - 1 loop
         U.D.Uses.Data (I).Next := Scopes.Data (U.D.Uses.Data (I).Of_What).First_Use;
         Scopes.Data (U.D.Uses.Data (I).Of_What).First_Use := I;
         for K in U.D.Uses.Data (I).Tokens.First .. U.D.Uses.Data (I).Tokens.Last - 1 loop
            U.Flag.Data (K).Use_At := U.D.Uses.Data (I).Tokens.First;
         end loop;
      end loop;
      if U.D.Main /= None then
         U.Name := Name_Of (Unicode_Text.Lower (Full_Name (U)));
      end if;
   end Prepare;

   function New_Unit (Text : String; Is_Body, Has_Origin : Boolean) return Unit_Access is
      Slot : Positive := 1;
   begin
      while Slot < All_Units.Count and then All_Units.Data (Slot) /= null loop
         Slot := Slot + 1;
      end loop;
      if Slot > Max_Slot then
         raise Constraint_Error with "too many texts at once";
      end if;
      while All_Units.Count <= Slot loop
         Unit_Lists.Append (All_Units, null);
      end loop;
      return U : constant Unit_Access := new Unit'(Slot       => Slot,
                                                   Is_Body    => Is_Body,
                                                   Has_Origin => Has_Origin,
                                                   others     => <>)
      do
         Syntax.Parse (U.Tree, Text);
         Declare_All (U.Tree, U.D);
         Prepare (U);
         All_Units.Data (Slot) := U;
      end return;
   end New_Unit;

   procedure Drop (Slot : Positive) is
      U : Unit_Access := In_Slot (Slot);
   begin
      Syntax.Free (U.Tree);
      Model.Free (U.D);
      Name_Lists.Free (U.Values);
      Flag_Lists.Free (U.Flag);
      Maps.Clear (U.Decls);
      Free (U);
      All_Units.Data (Slot) := null;
   end Drop;

   function In_Slot (Slot : Positive) return Unit_Access is
   begin
      if Slot >= All_Units.Count or else All_Units.Data (Slot) = null then
         raise Constraint_Error with "no text" & Slot'Image;
      end if;
      return All_Units.Data (Slot);
   end In_Slot;

   function Full_Name (U : Unit_Access) return String is
      S : Symbol renames U.D.Symbols.Data (U.D.Main);
      R : constant Syntax.Token_Range :=
        (if S.Has_Full and then S.Item /= None then U.Tree.Items.Data (S.Item).Name else No_Range);
   begin
      return (if Is_Set (R) then Joined (U.Tree.Source, R.First, R.Last) else Image (U, S.Tok));
   end Full_Name;

   function Behind_Pragmas (U : Unit_Access) return Natural is
      K : Natural := 0;
      E : Natural;
   begin
      while V (U, K) = K_Pragma loop
         E := K;
         while E < Size (U) and then Image (U, E) /= ";" loop
            E := E + 1;
         end loop;
         exit when E = Size (U);
         K := E + 1;
      end loop;
      return K;
   end Behind_Pragmas;

   function Is_Version (S : String) return Boolean is
     (S'Length in 6 .. 8
        and then Unicode_Text.Lower (S (S'First .. S'First + 3)) = "ada_"
        and then (for all C of S (S'First + 4 .. S'Last) => C in '0' .. '9'));

   function Version_Token (U : Unit_Access) return Integer is
   begin
      for K in 1 .. Behind_Pragmas (U) - 1 loop
         if V (U, K - 1) = K_Pragma and then Is_Version (Image (U, K)) then
            return K;
         end if;
      end loop;
      return None;
   end Version_Token;

   function Version_Year (U : Unit_Access) return Natural is
      K : constant Integer := Version_Token (U);

      function Year (S : String) return Natural is
        (Natural'Value (S (S'First + 4 .. S'Last)) + (if S'Length = 6 then 1_900 else 0));
   begin
      return (if K = None then 0 else Year (Image (U, K)));
   end Version_Year;

   function Version_Line (U : Unit_Access) return String is
      K : constant Integer := Version_Token (U);
   begin
      return (if K = None then "" else "pragma " & Image (U, K) & ";" & ASCII.LF & ASCII.LF);
   end Version_Line;

   function First_Of (U : Unit_Access; Scope : Integer; N : Name) return Integer is
      I : Integer;
   begin
      if Scope = None then
         return None;
      end if;
      I := Maps.Get (U.Decls, Maps.Pair (Scope + 1, Natural (N)));
      return (if I = Maps.Absent then None else I);
   end First_Of;

end Units;
