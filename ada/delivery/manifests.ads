--  SPDX-License-Identifier: AGPL-3.0-or-later

with Projects; use Projects;

--  The crates of a project: a shared one at the root and one for each target, because Alire cannot make a
--  dependency depend on the board. They follow spike1_pico_board, spike2_avr and spike3_esp of Ada Machine.
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.
--
--  The shared crate depends on what every selected target can use: the crates of Ada Machine without a HAL, and those
--  that the person added. The crate of a target adds the HAL, compiler and runtime, and the crates that only some of
--  the targets can use. Crates of Ada Machine are pinned to the folder that ada-machine.sh fetches, see Fixes.
--  All functions return the whole text of a file, named behind them; the functions for a board need a selected one.
--  Called by Delivery; Scripts asks for the images. Storage.Manifests in ada/storage reads the shared manifest back.
package Manifests is

   function Shared_Manifest (P : Project) return String;             --  alire.toml
   function Shared_Project (P : Project) return String;              --  <crate>.gpr
   function Board_Manifest (P : Project; B : Boards) return String;  --  boards/<target>/alire.toml
   function Board_Project (P : Project; B : Boards) return String;   --  boards/<target>/<crate>.gpr
   Jorvik : constant String;                                         --  boards/esp32c3/jorvik.adc

   function Has_Image (P : Project; B : Boards) return Boolean is (B /= ESP32C3 and then Main (P) /= "");
   --  Does a build end with an image for the board? Without one, its sources are only checked.

   function Image_Name (P : Project; B : Boards) return String is
     (Crate (P) & (case B is when Pico => ".uf2", when Uno => ".hex", when ESP32C3 => ""));
   --  Its file in boards/<target>/bin. Only for a board that Has_Image.

private

   Jorvik : constant String :=
     "--  The tasking profile of this board's runtime" & ASCII.LF
     & "pragma Profile (Jorvik);" & ASCII.LF
     & "pragma Partition_Elaboration_Policy (Sequential);" & ASCII.LF;

end Manifests;
