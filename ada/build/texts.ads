--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Strings.Hash;
with Bridge;
with JSON;

--  Small helpers for reading what the compiler prints, and for the sentences made of it. Texts are UTF-8. White space
--  is what \s matches in JavaScript, see Unicode_Text.
package Texts is

   LF : constant Character := Character'Val (10);

   --  Texts of files by the names of the files
   package Text_Maps is new Ada.Containers.Indefinite_Hashed_Maps (String, String, Ada.Strings.Hash, "=");

   --  Places in a list by the names of what stands there
   package Index_Maps is new Ada.Containers.Indefinite_Hashed_Maps (String, Positive, Ada.Strings.Hash, "=");

   --  The texts of a call: List has [name, bytes] of each, Data holds one behind the other.
   --  Constraint_Error if Data is too short.
   function To_Map (List : JSON.Value; Data : Bridge.Bytes) return Text_Maps.Map;

   --  Name of the file that holds a unit, by GNAT's convention. Children of A, G, I and S get a tilde, because a-, g-,
   --  i- and s- are the runtime's. The same as fileName in src/platform/names.js.
   function File_Name (Unit : String; Is_Spec : Boolean) return String;

   --  A file name without its ending of four characters
   function Base (File : String) return String;

   --  Letters, digits and underscores of ASCII
   function Is_Word (C : Character) return Boolean;

   --  The index in S of the first Pattern at From or behind it, or 0
   function Find (S, Pattern : String; From : Integer) return Natural;

   --  Does Pattern stand at I? I may be any number.
   function Is_At (S, Pattern : String; I : Integer) return Boolean;

   --  The index behind the run of characters that begins at From: digits, or everything but white space
   function After_Digits (S : String; From : Integer) return Integer;
   function After_Visible (S : String; From : Integer) return Integer;

   --  S without Prefix, if it begins with that
   function Without_Start (S, Prefix : String) return String;

   --  Every Old replaced by New_Text
   function Replaced (S, Old, New_Text : String) return String;

   --  "12,345"; "12,345 bytes" or "1 byte"
   function Grouped (N : JSON.Number) return String;
   function In_Bytes (N : JSON.Number) return String;

   --  Is Element among the strings of an array?
   function Holds (List : JSON.Value; Element : String) return Boolean;

end Texts;
