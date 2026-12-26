--  SPDX-License-Identifier: AGPL-3.0-or-later
with Storage.Strings; use Storage.Strings;

--  What the IDE reads from an alire.toml and changes in one. Everything else in the file stays as it is.
--  Alire refuses keys it does not know, so targets and runtime are kept in comments:
--     # targets = ["pico","uno"]
--     # runtime = "light"
--     # project = "WeatherStation"       only if the name cannot be told from that of the crate
--  The Manifests package of ada/delivery writes new manifests with these comments; Storage.Layout calls this package.
--
--  This is no TOML parser. The file is read line by line: "[" begins a table, "key = value" stands on one line, and
--  dependencies are only seen in tables headed [[depends-on]] or [depends-on]. Lines may end in LF or CR LF.
package Storage.Manifests is

   function Crate_Name (Text : String) return String;                         --  "" if there is none

   function Title (Text : String) return String;
   --  The project's name, from that comment or from the description that the IDE wrote; "" if neither fits the name of
   --  the crate. It fits if Projects in ada/delivery would derive this crate name from it; so a manifest whose crate
   --  was renamed by hand does not keep the old title.

   function Without_Title (Text : String) return String;                      --  the same manifest without the comment
   --  Only for a manifest as the IDE writes it: the line is cut from the first "# project = " on, wherever that stands.

   function Targets (Text : String) return String_Vectors.Vector;             --  empty if they are not named
   --  As they stand there: the caller has to check that there are such targets. Empty also if it is not a JSON array.

   function Runtime (Text : String) return String;                            --  "" if it is not named

   function Dependencies (Text : String) return String_Vectors.Vector;
   --  The names of the crates it depends on, in the order of the file, without their versions

   function Changed
     (Text : String; Targets : String_Vectors.Vector; Runtime : String; Add, Remove : String_Vectors.Vector; Like : String := "") return String;
   --  Text with these targets and this runtime, with the dependencies Add and without the dependencies Remove. Crates
   --  in Add that are there already stay as they are. The result has the line ends of Text and ends with one.
   --  Like is the manifest that the IDE would write, followed by the one it would have written before, or "".
   --  From it come the versions and pins of added crates; without it they get the version "*" and no pin. The pin of a
   --  removed crate goes only if it stands there too: any other one was written by a person.

end Storage.Manifests;
