--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What the IDE reads from an alire.toml and changes in one. Everything else in the file stays as it is.
--  Alire refuses keys it does not know, so targets and runtime are kept in comments:
--     # targets = ["pico","uno"]
--     # runtime = "light"
with Storage.Strings; use Storage.Strings;

package Storage.Manifests is

   function Crate_Name (Text : String) return String;                         --  "" if there is none
   function Targets (Text : String) return String_Vectors.Vector;             --  empty if they are not named
   function Runtime (Text : String) return String;                            --  "" if it is not named
   function Dependencies (Text : String) return String_Vectors.Vector;

   function Changed
     (Text : String; Targets : String_Vectors.Vector; Runtime : String; Add, Remove : String_Vectors.Vector) return String;

end Storage.Manifests;
