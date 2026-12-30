--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Fixed;

--  Small helpers for text, shared by the packages of this module. Strings are UTF-8; Lower, Upper and Mixed work byte
--  by byte as if they were Latin-1, so they are meant for names in ASCII.
package Texts is

   package Lists is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   package Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);

   function Lower (S : String) return String renames Ada.Characters.Handling.To_Lower;
   function Upper (S : String) return String renames Ada.Characters.Handling.To_Upper;
   function Trim (S : String) return String is (Ada.Strings.Fixed.Trim (S, Ada.Strings.Both));
   function Starts (S, Prefix : String) return Boolean is
     (S'Length >= Prefix'Length and then S (S'First .. S'First + Prefix'Length - 1) = Prefix);
   function Ends (S, Suffix : String) return Boolean is
     (S'Length >= Suffix'Length and then S (S'Last - Suffix'Length + 1 .. S'Last) = Suffix);
   function Contains (S, Part : String) return Boolean is (Ada.Strings.Fixed.Index (S, Part) > 0);
   function Image (I : Integer) return String is (Trim (I'Image));

   --  Empty parts are left out, so the answer is empty if S has nothing but separators. An empty Separator divides
   --  nothing.
   function Split (S, Separator : String) return Lists.Vector;
   function Split (S : String; Separator : Character) return Lists.Vector is (Split (S, String'(1 => Separator)));

   --  Replaces every Old, from left to right; what By brings in is not looked at again. S itself if Old is empty.
   function Replace (S, Old, By : String) return String;

   --  A capital at the start and after "_" and ".", all else in lower case: rp2040_hal -> Rp2040_Hal
   function Mixed (S : String) return String;

   function Join (L : Lists.Vector; Between : String) return String;

end Texts;
