--  SPDX-License-Identifier: AGPL-3.0-or-later

with Ada.Strings.Unbounded;
with JSON;

--  What the page says about a project, and the names that follow from it. Manifests and Scripts write their files from
--  these functions only, so that a name is the same in all of them.
package Projects is

   use Ada.Strings.Unbounded;

   subtype Text is Unbounded_String;                        --  a file that is being written
   procedure Line (T : in out Text; S : String := "");      --  adds S and a line feed

   type Boards is (Pico, Uno, ESP32C3);
   function Id (B : Boards) return String;                  --  as in src/platform/targets.js

   type Board_Set is array (Boards) of Boolean;

   subtype Project is JSON.Value;
   --  The page passes: name, profile, docs (their ids), crates (name, version, only),
   --  targets (id, name, hal, compiler, runtime), ci (path => text), folder (within its repository, "" for the top),
   --  lock (releases of crates from Alire, see Locks)
   --  The name is an Ada identifier. The profile is the id of a runtime: light, light-tasking or embedded. crates are
   --  those that the person added; only lists the ids of the targets that can use one, null means all. compiler and
   --  runtime are a crate and its version, separated by a space. An unknown target raises Constraint_Error.

   function Title (P : Project) return String is (P.Str ("name"));
   function Crate (P : Project) return String;              --  the shared crate, a name that Alire accepts
   function Unit (P : Project) return String;               --  its project in blink.gpr: Blink
   --  The title, cut if it is long, with "_App" behind it if a crate or project file of that name exists already.
   --  Names of less than three characters, which Alire refuses, and those that begin with "gnat_" get it too.

   function Crate (P : Project; B : Boards) return String is (Crate (P) & "_" & Id (B));
   function Unit (P : Project; B : Boards) return String;   --  the project of this board's crate: Blink_Pico
   function Main (P : Project) return String;               --  file of the start procedure, "" if there is none
   --  Main if there is one, else the procedure with the name of the project

   function Profile (P : Project) return String is (P.Str ("profile"));
   function Tasking (P : Project) return Boolean is (Profile (P) /= "light");
   function Selected (P : Project) return Board_Set;        --  the targets of the project

   function Fact (P : Project; B : Boards; Name : String) return String;       --  of a selected board
   --  The member Name of its entry in targets, "" if it has none. Constraint_Error if B is not selected.

   function Fact_Name (S : String) return String;           --  "gnat_arm_elf 16.1.0": what stands before the space
   function Fact_Version (S : String) return String;        --  and after it
   --  Without a space, all of it is the name, and the version is "".

   function Is_Own (Crate : String) return Boolean;
   --  Crates in the repository of Ada Machine

   procedure For_Crates (P : Project; Visit : not null access procedure (Name, Version : String; On : Board_Set));
   --  Crates which the person added, one call for each. On tells which of the selected boards can use it.
   --  Version may be "": it is not known then.

end Projects;
