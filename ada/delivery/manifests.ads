--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The crates of a project: a shared one at the root and one for each target, because Alire cannot make a
--  dependency depend on the board. They follow spike1_pico_board, spike2_avr and spike3_esp of Ada Machine.
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.

with Projects; use Projects;

package Manifests is

   function Shared_Manifest (P : Project) return String;             --  alire.toml
   function Shared_Project (P : Project) return String;              --  <crate>.gpr
   function Board_Manifest (P : Project; B : Boards) return String;  --  boards/<target>/alire.toml
   function Board_Project (P : Project; B : Boards) return String;   --  boards/<target>/<crate>.gpr
   Jorvik : constant String;                                         --  boards/esp32c3/jorvik.adc

   --  Does a build end with an image for the board? Without one, its sources are only checked.
   function Has_Image (P : Project; B : Boards) return Boolean is (B /= ESP32C3 and then Main (P) /= "");
   function Image_Name (P : Project; B : Boards) return String is
     (Crate (P) & (case B is when Pico => ".uf2", when Uno => ".hex", when ESP32C3 => ""));

private

   Jorvik : constant String :=
     "--  The tasking profile of this board's runtime" & ASCII.LF
     & "pragma Profile (Jorvik);" & ASCII.LF
     & "pragma Partition_Elaboration_Policy (Sequential);" & ASCII.LF;

end Manifests;
