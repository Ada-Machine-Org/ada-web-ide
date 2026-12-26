--  SPDX-License-Identifier: AGPL-3.0-or-later

with Ada.Strings.Unbounded;
with JSON;

--  What the page says about a project, and the names that follow from it. Manifests and Scripts write their files from
--  these functions only, so that a name is the same in all of them.
package Projects is

   use Ada.Strings.Unbounded;

   --  A file that is being written
   subtype Text is Unbounded_String;

   --  Adds S and a line feed
   procedure Line (T : in out Text; S : String := "");

   type Boards is (Pico, Uno, ESP32C3);

   --  As in src/platform/targets.js
   function Id (B : Boards) return String;

   type Board_Set is array (Boards) of Boolean;

   --  The page passes: name, profile, docs (their ids), crates (name, version, only),
   --  targets (id, name, hal, compiler, runtime), ci (path => text), folder (within its repository, "" for the top),
   --  lock (releases of crates from Alire, see Locks)
   --  The name is an Ada identifier. The profile is the id of a runtime: light, light-tasking or embedded. crates are
   --  those that the person added; only lists the ids of the targets that can use one, null means all. compiler and
   --  runtime are a crate and its version, separated by a space. An unknown target raises Constraint_Error.
   subtype Project is JSON.Value;

   function Title (P : Project) return String is (P.Str ("name"));

   --  Crate: the shared crate, a name that Alire accepts. Unit: its project in blink.gpr: Blink.
   --  Both are the title, cut if it is long, with "_App" behind it if a crate or project file of that name exists
   --  already. Names of less than three characters, which Alire refuses, and those that begin with "gnat_" get it too.
   function Crate (P : Project) return String;
   function Unit (P : Project) return String;

   function Crate (P : Project; B : Boards) return String is (Crate (P) & "_" & Id (B));

   --  The project of this board's crate: Blink_Pico
   function Unit (P : Project; B : Boards) return String;

   --  File of the start procedure: Main if there is one, else the procedure with the name of the project; "" if there
   --  is none
   function Main (P : Project) return String;

   function Profile (P : Project) return String is (P.Str ("profile"));
   function Tasking (P : Project) return Boolean is (Profile (P) /= "light");

   --  The targets of the project
   function Selected (P : Project) return Board_Set;

   --  Of a selected board: the member Name of its entry in targets, "" if it has none. Constraint_Error if B is not
   --  selected.
   function Fact (P : Project; B : Boards; Name : String) return String;

   --  "gnat_arm_elf 16.1.0": Fact_Name is what stands before the space, and Fact_Version what stands after it.
   --  Without a space, all of it is the name, and the version is "".
   function Fact_Name (S : String) return String;
   function Fact_Version (S : String) return String;

   --  Crates in the repository of Ada Machine
   function Is_Own (Crate : String) return Boolean;

   --  Crates which the person added, one call for each. On tells which of the selected boards can use it.
   --  Version may be "": it is not known then.
   procedure For_Crates (P : Project; Visit : not null access procedure (Name, Version : String; On : Board_Set));

end Projects;
