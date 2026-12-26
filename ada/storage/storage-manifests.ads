--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What the IDE reads from an alire.toml and changes in one. Everything else in the file stays as it is.
--  Alire refuses keys it does not know, so targets and runtime are kept in comments:
--     # targets = ["pico","uno"]
--     # runtime = "light"
--     # project = "WeatherStation"       only if the name cannot be told from that of the crate
with Storage.Strings; use Storage.Strings;

package Storage.Manifests is

   function Crate_Name (Text : String) return String;                         --  "" if there is none
   --  The project's name, from that comment or from the description that the IDE wrote; "" if neither fits the name of the crate
   function Title (Text : String) return String;
   function Without_Title (Text : String) return String;                      --  the same manifest without the comment
   function Targets (Text : String) return String_Vectors.Vector;             --  empty if they are not named
   function Runtime (Text : String) return String;                            --  "" if it is not named
   function Dependencies (Text : String) return String_Vectors.Vector;

   --  Like is the manifest that the IDE would write, followed by the one it would have written before, or "".
   --  From it come the versions and pins of added crates. The pin of a removed crate goes only if it stands there too.
   function Changed
     (Text : String; Targets : String_Vectors.Vector; Runtime : String; Add, Remove : String_Vectors.Vector; Like : String := "") return String;

end Storage.Manifests;
