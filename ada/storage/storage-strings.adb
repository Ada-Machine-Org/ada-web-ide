--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Long_Texts;
package body Storage.Strings is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   function Lower (S : String) return String is
     [for I in S'Range => (if S (I) in 'A' .. 'Z' then Character'Val (Character'Pos (S (I)) + 32) else S (I))];

   function Trimmed (S : String) return String is
      First : Integer := S'First;
      Last  : Integer := S'Last;
   begin
      while First <= Last and then S (First) <= ' ' loop
         First := First + 1;
      end loop;
      while Last >= First and then S (Last) <= ' ' loop
         Last := Last - 1;
      end loop;
      return S (First .. Last);
   end Trimmed;

   function Starts (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);

   function Ends (S, Suffix : String) return Boolean is
     (S'Length >= Suffix'Length and then S (S'Last - Suffix'Length + 1 .. S'Last) = Suffix);

   function Without (S, Suffix : String) return String is
     (if Ends (S, Suffix) then S (S'First .. S'Last - Suffix'Length) else S);

   function Find (S, Pattern : String; From : Positive) return Natural is
   begin
      for I in From .. S'Last - Pattern'Length + 1 loop
         if S (I .. I + Pattern'Length - 1) = Pattern then
            return I;
         end if;
      end loop;
      return 0;
   end Find;

   function Unix (S : String) return String is
      function Is_Kept (I : Positive) return Boolean is (S (I) /= CR or else I = S'Last or else S (I + 1) /= LF);
      Size, N : Natural := 0;
   begin
      for I in S'Range loop
         Size := Size + Boolean'Pos (Is_Kept (I));
      end loop;
      return R : String (1 .. Size) do
         for I in S'Range loop
            if Is_Kept (I) then
               N := N + 1;
               R (N) := S (I);
            end if;
         end loop;
      end return;
   end Unix;

   function Split (S : String; Separator : Character) return String_Vectors.Vector is
      From : Integer := S'First;
   begin
      return R : String_Vectors.Vector do
         for I in S'Range loop
            if S (I) = Separator then
               R.Append (S (From .. I - 1));
               From := I + 1;
            end if;
         end loop;
         R.Append (S (From .. S'Last));
      end return;
   end Split;

   function Unit_Case (S : String) return String is
      Up : Boolean := True;
   begin
      return R : String (1 .. S'Length) := S do
         for C of R loop
            if Up and then C in 'a' .. 'z' then
               C := Character'Val (Character'Pos (C) - 32);
            end if;
            Up := C in '_' | '.';
         end loop;
      end return;
   end Unit_Case;

   --  The index of the last "/", or that before the first character, so that the slices in Folder and File are
   --  right without one
   function Slash (Path : String) return Natural is
   begin
      for I in reverse Path'Range loop
         if Path (I) = '/' then
            return I;
         end if;
      end loop;
      return Path'First - 1;
   end Slash;

   function Folder (Path : String) return String is (Path (Path'First .. Slash (Path) - 1));
   function File (Path : String) return String is (Path (Slash (Path) + 1 .. Path'Last));
   function Join (Folder, Name : String) return String is (if Folder = "" then Name else Folder & "/" & Name);

   function To_Vector (V : JSON.Value) return String_Vectors.Vector is
   begin
      return R : String_Vectors.Vector do
         for I in 1 .. (if V.Is_Null then 0 else V.Length) loop
            R.Append (V.Item (I).Str);
         end loop;
      end return;
   end To_Vector;

   function To_Set (V : String_Vectors.Vector) return String_Sets.Set is
   begin
      return R : String_Sets.Set do
         for S of V loop
            R.Include (S);
         end loop;
      end return;
   end To_Set;
   function To_Set (V : JSON.Value) return String_Sets.Set is (To_Set (To_Vector (V)));

   function To_Map (V : JSON.Value) return String_Maps.Map is
   begin
      return R : String_Maps.Map do
         for I in 1 .. (if V.Is_Null then 0 else V.Length) loop
            if not V.Item (I).Is_Null then
               R.Include (V.Name (I), V.Item (I).Str);
            end if;
         end loop;
      end return;
   end To_Map;

   function To_JSON (V : String_Vectors.Vector) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Array do
         for S of V loop
            R.Append (JSON."+" (S));
         end loop;
      end return;
   end To_JSON;

   function To_JSON (M : String_Maps.Map) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         for C in M.Iterate loop
            R.Set (String_Maps.Key (C), String_Maps.Element (C));
         end loop;
      end return;
   end To_JSON;

end Storage.Strings;
