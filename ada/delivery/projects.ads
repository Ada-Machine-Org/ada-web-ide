--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What the page says about a project, and the names that follow from it.

with Ada.Strings.Unbounded;
with JSON;

package Projects is

   use Ada.Strings.Unbounded;

   subtype Text is Unbounded_String;
   procedure Line (T : in out Text; S : String := "");      --  adds S and a line feed

   type Boards is (Pico, Uno, ESP32C3);
   function Id (B : Boards) return String;                  --  as in src/platform/targets.js
   type Board_Set is array (Boards) of Boolean;

   --  The page passes: name, profile, docs (their ids), crates (name, version, only),
   --  targets (id, name, hal, compiler, runtime), ci (path => text), folder (within its repository, "" for the top),
   --  lock (releases of crates from Alire, see Locks)
   subtype Project is JSON.Value;

   function Title (P : Project) return String is (P.Str ("name"));
   function Crate (P : Project) return String;              --  the shared crate, a name that Alire accepts
   function Unit (P : Project) return String;               --  its project in blink.gpr: Blink
   function Crate (P : Project; B : Boards) return String is (Crate (P) & "_" & Id (B));
   function Unit (P : Project; B : Boards) return String;
   function Main (P : Project) return String;               --  file of the start procedure, "" if there is none
   function Profile (P : Project) return String is (P.Str ("profile"));
   function Tasking (P : Project) return Boolean is (Profile (P) /= "light");
   function Selected (P : Project) return Board_Set;
   function Fact (P : Project; B : Boards; Name : String) return String;       --  of a selected board
   function Fact_Name (S : String) return String;           --  "gnat_arm_elf 16.1.0": what stands before the space
   function Fact_Version (S : String) return String;        --  and after it

   --  Crates in the repository of Ada Machine
   function Is_Own (Crate : String) return Boolean;
   --  Crates which the person added, one call for each. Boards tells which of the selected ones can use it.
   procedure For_Crates (P : Project; Visit : not null access procedure (Name, Version : String; On : Board_Set));

end Projects;
