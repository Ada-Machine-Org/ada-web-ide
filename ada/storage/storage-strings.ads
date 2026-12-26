--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Small helpers for text and paths. Paths use "/" and never begin with it.
with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Indefinite_Ordered_Sets;
with Ada.Containers.Indefinite_Vectors;
with JSON;

package Storage.Strings is

   LF : constant Character := Character'Val (10);
   CR : constant Character := Character'Val (13);

   package String_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   package String_Sets is new Ada.Containers.Indefinite_Ordered_Sets (String);
   package String_Maps is new Ada.Containers.Indefinite_Ordered_Maps (String, String);

   function Lower (S : String) return String;               --  ASCII letters only
   function Trimmed (S : String) return String;             --  without white space at both ends
   function Starts (S, Prefix : String) return Boolean;
   function Ends (S, Suffix : String) return Boolean;
   function Without (S, Suffix : String) return String;    --  S, less the suffix if it ends with that
   function Find (S, Pattern : String; From : Positive) return Natural;       --  0 if it is not there
   function Unix (S : String) return String;                --  CR LF becomes LF
   function Split (S : String; Separator : Character) return String_Vectors.Vector;
   function Unit_Case (S : String) return String;           --  climate_station -> Climate_Station

   function Folder (Path : String) return String;           --  "" for a file at the top
   function File (Path : String) return String;
   function Join (Folder, Name : String) return String;

   --  From JSON: an array of strings, or an object whose members are strings (null ones are left out)
   function To_Vector (V : JSON.Value) return String_Vectors.Vector;
   function To_Set (V : JSON.Value) return String_Sets.Set;
   function To_Set (V : String_Vectors.Vector) return String_Sets.Set;
   function To_Map (V : JSON.Value) return String_Maps.Map;
   function To_JSON (V : String_Vectors.Vector) return JSON.Value;
   function To_JSON (M : String_Maps.Map) return JSON.Value;

end Storage.Strings;
