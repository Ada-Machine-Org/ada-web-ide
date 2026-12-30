--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Long_Texts;
with Unicode_Text;

package body Texts is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use type JSON.Number;

   function To_Map (List : JSON.Value; Data : Bridge.Bytes) return Text_Maps.Map is
      From : Integer := Data'First;
   begin
      return M : Text_Maps.Map do
         for I in 1 .. List.Length loop
            declare
               One  : constant JSON.Value := List.Item (I);
               Size : constant Natural := One.Item (2).Int;
            begin
               M.Include (One.Item (1).Str, Bridge.To_String (Data (From .. From + Size - 1)));
               From := From + Size;
            end;
         end loop;
      end return;
   end To_Map;

   function File_Name (Unit : String; Is_Spec : Boolean) return String is
      Name : String := Unicode_Text.Lower (Unit);
   begin
      for C of Name loop
         if C = '.' then
            C := '-';
         end if;
      end loop;
      if Name'Length > 1 and then Name (1) in 'a' | 'g' | 'i' | 's' and then Name (2) = '-' then
         Name (2) := '~';
      end if;
      return Name & (if Is_Spec then ".ads" else ".adb");
   end File_Name;

   function Base (File : String) return String is (File (File'First .. File'Last - 4));

   function Is_Word (C : Character) return Boolean is (C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_');

   function Find (S, Pattern : String; From : Integer) return Natural is
     (if From > S'Last then 0 else Ada.Strings.Fixed.Index (S, Pattern, From));

   function Is_At (S, Pattern : String; I : Integer) return Boolean is
     (I >= S'First and then I <= S'Last - Pattern'Length + 1 and then S (I .. I + Pattern'Length - 1) = Pattern);

   function After_Digits (S : String; From : Integer) return Integer is
      I : Integer := From;
   begin
      while I <= S'Last and then S (I) in '0' .. '9' loop
         I := I + 1;
      end loop;
      return I;
   end After_Digits;

   function After_Visible (S : String; From : Integer) return Integer is
      I : Integer := From;
   begin
      while I <= S'Last and then Unicode_Text.Space_At (S, I) = 0 loop
         I := I + 1;
      end loop;
      return I;
   end After_Visible;

   function Without_Start (S, Prefix : String) return String is
     (if Is_At (S, Prefix, S'First) then S (S'First + Prefix'Length .. S'Last) else S);

   function Replaced (S, Old, New_Text : String) return String is
      R    : Unbounded_String;
      From : Integer := S'First;
      I    : Natural;
   begin
      loop
         I := Find (S, Old, From);
         exit when I = 0;
         Append (R, S (From .. I - 1) & New_Text);
         From := I + Old'Length;
      end loop;
      return To_String (R) & S (From .. S'Last);
   end Replaced;

   function Grouped (N : JSON.Number) return String is
      Image : constant String := Long_Long_Integer'Image (Long_Long_Integer (abs N));
      R     : Unbounded_String := To_Unbounded_String (if N < 0.0 then "-" else "");
   begin
      for I in 2 .. Image'Last loop
         Append (R, Image (I));
         if I < Image'Last and then (Image'Last - I) mod 3 = 0 then
            Append (R, ',');
         end if;
      end loop;
      return To_String (R);
   end Grouped;

   function In_Bytes (N : JSON.Number) return String is (Grouped (N) & (if N = 1.0 then " byte" else " bytes"));

   function Holds (List : JSON.Value; Element : String) return Boolean is
     (for some I in 1 .. List.Length => List.Item (I).Str = Element);

end Texts;
