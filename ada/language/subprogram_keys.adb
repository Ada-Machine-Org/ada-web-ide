--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
use Ada.Strings.Unbounded;
with Growing;
with Interfaces;
with Long_Texts;
with Maps;
with Model;
use Model;
with Names;
with Output;
with Syntax;
with Tokens;
with Unicode_Text;
with Units;
use Units;

package body Subprogram_Keys is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   type Found_Symbol is record
      R         : Ref;
      Key, Path : Names.Name;
   end record;
   package Symbol_Lists is new Growing (Found_Symbol);
   package Number_Lists is new Growing (Positive);

   Found : Symbol_Lists.List;  --  the answer of Find_All, kept only for its memory
   Lines : Number_Lists.List;  --  of the tokens of all files of Declared, one file behind the other

   --  Spellings as keys of a map; none of them is empty.
   function Map_Key (N : Names.Name) return Maps.Key is (Interfaces.Unsigned_64 (N));

   function Symbol_Of (R : Ref) return Symbol is (R.U.D.Symbols.Data (R.S));

   --  The symbol in whose scope this one is declared, or None
   function Owner (R : Ref) return Integer is
      Scope : Integer := Symbol_Of (R).Scope;
   begin
      while Scope /= Model.None and then R.U.D.Scopes.Data (Scope).Owner = Model.None loop
         Scope := R.U.D.Scopes.Data (Scope).Parent;
      end loop;
      return
        (if Scope = Model.None or else R.U.D.Scopes.Data (Scope).Owner = R.S then Model.None
         else R.U.D.Scopes.Data (Scope).Owner);
   end Owner;

   --  Names from the unit down to the symbol, as written
   function Path (R : Ref) return String is
      Above : constant Integer := (if R.S = R.U.D.Main then Model.None else Owner (R));
      Name  : constant String := (if R.S = R.U.D.Main then Full_Name (R.U) else Image (R.U, Symbol_Of (R).Tok));
   begin
      return (if Above = Model.None then Name else Path ((R.U, Above)) & "." & Name);
   end Path;

   --  The tokens with a blank between two of them, in lower case except for strings and characters
   function Text (U : Unit_Access; Of_Tokens : Syntax.Token_Range) return String is
      R : Unbounded_String;
   begin
      if Is_Set (Of_Tokens) then
         for K in Of_Tokens.First .. Of_Tokens.Last - 1 loop
            Append (R, (if K = Of_Tokens.First then "" else " ") & Names.Image (Value (U, K)));
         end loop;
      end if;
      return To_String (R);
   end Text;

   function Plain_Key (R : Ref) return String is
      S      : constant Symbol := Symbol_Of (R);
      Result : constant String := Text (R.U, S.Subtype_Mark);
      P      : Unbounded_String;
   begin
      for I in S.First_Parameter .. S.First_Parameter + S.Parameters - 1 loop
         Append (P, (if I = S.First_Parameter then "" else "; ") & Text (R.U, R.U.D.Symbols.Data (I).Subtype_Mark));
      end loop;
      return
        Unicode_Text.Lower (Path (R)) & " (" & To_String (P) & ")" & (if Result = "" then "" else " " & Result);
   end Plain_Key;

   --  Fills Found
   procedure Find_All (W : World; Slots : JSON.Value) is
      Count : Maps.Map;  --  of the symbols with a key
      Open  : Maps.Map;  --  the last declaration with a key to which no body is linked: its place in Found, or -1

      --  A later one with the same key
      function Numbered (Key : Names.Name; N : Positive) return Names.Name is
         Image : constant String := N'Image;
      begin
         return Names.Name_Of (Names.Image (Key) & " #" & Image (2 .. Image'Last));
      end Numbered;

      procedure Add (R : Ref) is
         S     : constant Symbol := Symbol_Of (R);
         Key   : constant Names.Name := Names.Name_Of (Plain_Key (R));
         Name  : constant Names.Name := Names.Name_Of (Path (R));
         Place : constant Integer := (if S.Side = In_Body then Maps.Get (Open, Map_Key (Key)) else Maps.Absent);
         N     : Positive;
      begin
         if Place >= 0 then
            declare
               D : constant Found_Symbol := Found.Data (Place);
            begin
               if Symbol_Of (D.R).Scope = S.Scope and then (D.R.U = R.U or else S.Scope = Model.None) then
                  Symbol_Lists.Append (Found, (R, D.Key, Name));
                  Maps.Set (Open, Map_Key (Key), -1);
                  return;
               end if;
            end;
         end if;
         N := Integer'Max (Maps.Get (Count, Map_Key (Key)), 0) + 1;
         Maps.Set (Count, Map_Key (Key), N);
         Symbol_Lists.Append (Found, (R, (if N > 1 then Numbered (Key, N) else Key), Name));
         if S.Side = In_Spec and then not S.Is_Complete and then Completion (W, R) = Nothing then
            Maps.Set (Open, Map_Key (Key), Found.Count - 1);
         end if;
      end Add;

   begin
      Symbol_Lists.Clear (Found);
      for I in 1 .. Slots.Length loop
         declare
            U : constant Unit_Access := In_Slot (Slots.Item (I).Int);
         begin
            for K in 0 .. U.D.Symbols.Count - 1 loop
               declare
                  S : Symbol renames U.D.Symbols.Data (K);
               begin
                  if S.Kind in Subprogram_Symbol | Task_Symbol
                    and then not S.Is_Formal
                    and then not S.Is_Abstract
                    and then Canonical (W, (U, K)) = (U, K)
                  then
                     Add ((U, K));
                  end if;
               end;
            end loop;
         end;
      end loop;
      Maps.Clear (Count);
      Maps.Clear (Open);
   end Find_All;

   function Keys (W : World; Slots : JSON.Value) return JSON.Value is
   begin
      Find_All (W, Slots);
      return List : constant JSON.Value := JSON.New_Array do
         for I in 0 .. Found.Count - 1 loop
            declare
               F   : Found_Symbol renames Found.Data (I);
               One : constant JSON.Value := JSON.New_Array;
            begin
               One.Append (JSON."+" (Names.Image (F.Key)));
               One.Append (JSON."+" (Names.Image (F.Path)));
               List.Append (One);
               Output.Put (F.R.U.Slot);
               Output.Put (F.R.S);
            end;
         end loop;
      end return;
   end Keys;

   function Declared (W : World; Slots, Files : JSON.Value; Texts : String) return JSON.Value is

      First_Line : array (1 .. Files.Length) of Natural;  --  where the lines of a file begin in Lines

      --  The place of the symbol's unit in Files, or 0
      function File_Of (R : Ref) return Natural is
      begin
         if Is_Symbol (R) then
            for I in First_Line'Range loop
               if Files.Item (I).Item (1).Int = R.U.Slot then
                  return I;
               end if;
            end loop;
         end if;
         return 0;
      end File_Of;

      --  As the result of a function the copy does not lie on the stack, which has 1 MB.
      function Part (From : Positive; Size : Natural) return String is
      begin
         return P : constant String (1 .. Size) := Texts (From .. From + Size - 1);
      end Part;

      procedure Read_Files is
         Source : Tokens.Source;
         From   : Positive := Texts'First;
      begin
         Number_Lists.Clear (Lines);
         for I in First_Line'Range loop
            declare
               Size : constant Natural := Files.Item (I).Item (3).Int;
               Text : constant String := Part (From, Size);
               Line : Positive := 1;
               Next : Positive := 1;
            begin
               First_Line (I) := Lines.Count;
               Tokens.Read (Source, Text);
               for K in 0 .. Tokens.Count (Source) - 1 loop
                  while Next <= Source.List.Data (K).From loop
                     if Text (Next) = ASCII.LF then
                        Line := Line + 1;
                     end if;
                     Next := Next + 1;
                  end loop;
                  Number_Lists.Append (Lines, Line);
               end loop;
               From := From + Size;
            end;
         end loop;
         Tokens.Free (Source);
      end Read_Files;

      Index : Maps.Map;  --  key to the place in the answer
      List  : constant JSON.Value := JSON.New_Array;

      procedure Add_Place (D : JSON.Value; R : Ref) is
         F : constant Natural := File_Of (R);
      begin
         if F > 0 and then Symbol_Of (R).Item /= Model.None then
            declare
               P : constant JSON.Value := JSON.New_Object;
            begin
               P.Set ("file", "/app/" & Files.Item (F).Item (2).Str);
               P.Set ("first", Lines.Data (First_Line (F) + R.U.Tree.Items.Data (Symbol_Of (R).Item).A));
               P.Set ("last", Lines.Data (First_Line (F) + Symbol_Of (R).Tok));
               D.Get ("places").Append (P);
            end;
         end if;
      end Add_Place;

   begin
      Read_Files;
      Find_All (W, Slots);
      for I in 0 .. Found.Count - 1 loop
         declare
            F : Found_Symbol renames Found.Data (I);
         begin
            if File_Of (F.R) > 0 then
               if Maps.Get (Index, Map_Key (F.Key)) = Maps.Absent then
                  declare
                     One : constant JSON.Value := JSON.New_Object;
                  begin
                     One.Set ("key", Names.Image (F.Key));
                     One.Set ("name", Unicode_Text.Lower (Names.Image (F.Path)));
                     One.Set ("instance", Symbol_Of (F.R).Is_Instance);
                     One.Set ("task", Symbol_Of (F.R).Kind = Task_Symbol);
                     One.Set ("places", JSON.New_Array);
                     List.Append (One);
                     Maps.Set (Index, Map_Key (F.Key), List.Length);
                  end;
               end if;
               Add_Place (List.Item (Maps.Get (Index, Map_Key (F.Key))), F.R);
               Add_Place (List.Item (Maps.Get (Index, Map_Key (F.Key))), Completion (W, F.R));
            end if;
         end;
      end loop;
      Maps.Clear (Index);
      return List;
   end Declared;

end Subprogram_Keys;
