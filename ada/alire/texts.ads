--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Small helpers for text, shared by the packages of this module.

with Ada.Characters.Handling;
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with Ada.Strings.Fixed;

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

   function Split (S, Separator : String) return Lists.Vector;                   --  empty parts are left out
   function Split (S : String; Separator : Character) return Lists.Vector is (Split (S, String'(1 => Separator)));
   function Replace (S, Old, By : String) return String;                         --  S itself if Old is empty
   function Mixed (S : String) return String;                                    --  rp2040_hal -> Rp2040_Hal
   function Join (L : Lists.Vector; Between : String) return String;

end Texts;
