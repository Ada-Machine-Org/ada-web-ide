--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with JSON;

--  Small helpers for text and paths, for the packages of this module. Paths use "/" and never begin with it.
--  Text is UTF-8 in ordinary Strings, so lengths and indexes count bytes. White space is every character up to ' '.
--  Results may be slices: do not expect them to begin at 1.
package Storage.Strings is

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   package String_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package String_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   package String_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);

   --  ASCII letters only
   function Lower (S : String) return String;

   --  Without white space at both ends
   function Trimmed (S : String) return String;

   function Starts (S, Prefix : String) return Boolean;
   function Ends (S, Suffix : String) return Boolean;

   --  S, less the suffix if it ends with that
   function Without (S, Suffix : String) return String;

   --  The index in S of the first match that starts at From or later, 0 if it is not there. From is an index of S, so
   --  S'First to begin with.
   function Find (S, Pattern : String; From : Positive) return Natural;

   --  CR LF becomes LF
   function Unix (S : String) return String;

   --  What stands between the separators, always at least one element: "" gives one empty string, and a text that ends
   --  with the separator has an empty one at the end.
   function Split (S : String; Separator : Character) return String_Vectors.Vector;

   --  climate_station -> Climate_Station
   function Unit_Case (S : String) return String;

   --  "" for a file at the top
   function Folder (Path : String) return String;

   --  The last part of the path
   function File (Path : String) return String;

   --  Name alone if Folder is ""
   function Join (Folder, Name : String) return String;

   --  From JSON: an array of strings, or an object whose members are strings (null ones are left out). Null counts as
   --  empty, and so does a value without elements, such as a number. JSON.Format_Error if an element is no string;
   --  To_Vector and To_Set do not allow null elements.
   function To_Vector (V : JSON.Value) return String_Vectors.Vector;
   function To_Set (V : JSON.Value) return String_Sets.Set;
   function To_Set (V : String_Vectors.Vector) return String_Sets.Set;
   function To_Map (V : JSON.Value) return String_Maps.Map;

   function To_JSON (V : String_Vectors.Vector) return JSON.Value;

   --  Members in the order of their names
   function To_JSON (M : String_Maps.Map) return JSON.Value;

end Storage.Strings;
