--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Characters.Handling;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Fixes; use Fixes;
with Long_Texts;

package body Manifests is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   function Image_Name (P : Project; B : Boards) return String is
     (Crate (P) & (case B is when Pico => ".uf2", when Uno => ".hex", when ESP32C3 => ""));

   --  Versions that src/platform/targets.js does not name. Native is the compiler of the computer, which checks the
   --  sources for the ESP32-C3.
   GPRbuild : constant String := "=26.0.1";
   Native   : constant String := "=16.1.0";
   AVR_RTS  : constant String := "=2.0.1";

   --  A line for the dependencies
   procedure Depends (T : in out Text; Crate, Version : String) is
   begin
      Line (T, Crate & " = """ & Version & """");
   end Depends;

   --  A line for the pins. Up leads from the crate to the folder of the project: "" or "../../".
   --  The community index has other crates named rp2040_hal, bme280 and avrada_rts. The range keeps the first two out
   --  (2.7.1 and 1.0.0 there; "^0.1.0-dev" would let 0.7.0 in). avrada_rts has the same version in both places,
   --  so only the pin decides. A pin wins over every index.
   procedure Pin (T : in out Text; Crate, Up : String) is
   begin
      Line (T, Crate & " = { path = """ & Up & Folder & Crate & """ }");
   end Pin;

   --  The name that is read back if only that of the crate is known: my_station -> My_Station
   function Unit_Case (S : String) return String is
     [for I in S'Range => (if I = S'First or else S (I - 1) = '_' then Ada.Characters.Handling.To_Upper (S (I)) else S (I))];

   --  At most 72 characters
   function Description (S : String) return String is (if S'Length > 72 then S (S'First .. S'First + 71) else S);

   --  What every manifest begins with. Storage.Manifests in ada/storage finds the project's name in the
   --  description of the shared one.
   procedure Head (T : in out Text; Name, About : String) is
   begin
      Line (T, "# Written by the Ada Machine IDE from targets, runtime and crates. Once edited by hand it stays as it is.");
      Line (T, "name = """ & Name & """");
      Line (T, "version = ""0.1.0-dev""");
      Line (T, "description = """ & Description (About) & """");
   end Head;

   --  Alire's own switches are not used, because the project files say them all.
   procedure No_Configuration (T : in out Text) is
   begin
      Line (T);
      Line (T, "[configuration]");
      Line (T, "disabled = true");
   end No_Configuration;

   --  Can all selected targets use the crate? Then it belongs to the shared crate, else to the crates of those
   --  that can.
   function On_All (P : Project; On : Board_Set) return Boolean is (On = Selected (P));

   --  The crates of Ada Machine that the shared crate depends on, one call for each
   procedure For_Own (P : Project; Visit : not null access procedure (Name : String)) is
      procedure Added (Name, Version : String; On : Board_Set) is
         pragma Unreferenced (Version);
      begin
         if Is_Own (Name) and then On_All (P, On) then
            Visit (Name);
         end if;
      end Added;
   begin
      Visit ("machine");
      Visit ("machine_blocking");
      Visit ("machine_async");
      Visit ("machine_regmap");
      if Tasking (P) then
         Visit ("machine_tasking");
      end if;
      For_Crates (P, Added'Access);
   end For_Own;

   function Version_Of (Version : String) return String is (if Version = "" then "*" else "=" & Version);

   function Shared_Manifest (P : Project) return String is
      T : Text;

      procedure Own (Name : String) is
      begin
         Depends (T, Name, Range_Own);
      end Own;

      procedure Pinned (Name : String) is
      begin
         Pin (T, Name, "");
      end Pinned;

      procedure Other (Name, Version : String; On : Board_Set) is
      begin
         if not Is_Own (Name) and then On_All (P, On) then
            Depends (T, Name, Version_Of (Version));
         end if;
      end Other;
   begin
      Head (T, Crate (P), Title (P) & ", an Ada Machine project");
      No_Configuration (T);
      Line (T);
      Line (T, "[[depends-on]]");
      For_Own (P, Own'Access);
      For_Crates (P, Other'Access);
      Line (T);
      Line (T, "# Fetched by ada-machine.sh");
      Line (T, "[[pins]]");
      For_Own (P, Pinned'Access);
      Line (T);
      Line (T, "# Read by the IDE only");
      declare
         Set : constant Board_Set := Selected (P);
         Ids : Text;
      begin
         for B in Boards loop
            if Set (B) then
               Append (Ids, (if Ids = "" then "" else ", ") & """" & Id (B) & """");
            end if;
         end loop;
         Line (T, "# targets = [" & To_String (Ids) & "]");
         Line (T, "# runtime = """ & Profile (P) & """");
         if Title (P) /= Unit_Case (Crate (P)) then
            Line (T, "# project = """ & Title (P) & """");
         end if;
      end;
      return To_String (T);
   end Shared_Manifest;

   function Shared_Project (P : Project) return String is
      T : Text;

      procedure Own (Name : String) is
      begin
         Line (T, "with """ & Name & ".gpr"";");
      end Own;

      procedure Other (Name, Version : String; On : Board_Set) is
         pragma Unreferenced (Version);
      begin
         if not Is_Own (Name) and then On_All (P, On) then
            Own (Name);
         end if;
      end Other;
   begin
      Line (T, "--  Written by the Ada Machine IDE. Once edited by hand it stays as it is.");
      Line (T, "--  What all targets share. It builds nothing itself, because the packages need a Board:");
      Line (T, "--  build the crates in boards/, or call ada-machine.sh.");
      For_Own (P, Own'Access);
      For_Crates (P, Other'Access);
      Line (T);
      Line (T, "abstract project " & Unit (P) & " is");
      Line (T, "   for Source_Dirs use ();");
      Line (T);
      Line (T, "   Sources      := Project'Project_Dir & ""src"";");
      Line (T, "   Ada_Switches := (""-g"", ""-gnatwa"", ""-gnatw.X"", ""-gnatW8"", ""-ffunction-sections"", ""-fdata-sections"");");
      Line (T, "end " & Unit (P) & ";");
      return To_String (T);
   end Shared_Project;

   function Board_Manifest (P : Project; B : Boards) return String is
      T        : Text;
      Runtime  : constant String := Fact (P, B, "runtime");
      Compiler : constant String := Fact (P, B, "compiler");
      HAL      : constant String := Fact (P, B, "hal");
      Atomic, Cortex, Tasks_Here : Boolean := False;
      Missing  : Text;

      --  Looks at the crates before anything is written: which of them need a setting, and which this board cannot
      --  use
      procedure Note (Name, Version : String; On : Board_Set) is
         pragma Unreferenced (Version);
      begin
         Atomic := Atomic or else Name in "atomic" | "bbqueue" | "usb_embedded";
         Cortex := Cortex or else Name = "cortex_m";
         if not On (B) then
            Append (Missing, (if Missing = "" then "" else ", ") & Name);
         end if;
      end Note;

      procedure Only_Here (Name, Version : String; On : Board_Set) is
      begin
         if On (B) and then not On_All (P, On) then
            Depends (T, Name, (if Is_Own (Name) then Range_Own else Version_Of (Version)));
         end if;
      end Only_Here;

      procedure Pin_Here (Name, Version : String; On : Board_Set) is
         pragma Unreferenced (Version);
      begin
         if Is_Own (Name) and then On (B) and then not On_All (P, On) then
            Pin (T, Name, "../../");
         end if;
      end Pin_Here;
   begin
      For_Crates (P, Note'Access);
      Tasks_Here := B = ESP32C3 and then not Tasking (P);             --  its runtime always has tasks
      Head (T, Crate (P, B), Title (P) & " on " & Fact (P, B, "name"));
      if Has_Image (P, B) then
         Line (T, "executables = [""" & Crate (P) & ".elf""]");
      else
         Line (T, "# No image: " & (if B = ESP32C3 then "Ada Machine cannot link programs for this board yet. The compiler of your computer checks the sources."
                                    else "the project has no procedure to start with."));
      end if;
      No_Configuration (T);
      if B /= ESP32C3 then
         Line (T);
         Line (T, "[configuration.values]");
      end if;
      case B is
         when Pico =>
            --  rp2040_hal expects 125 MHz, the runtime's default, fixed here: 12 MHz / 1 * 125 / 6 / 2.
            --  One core, like the runtime in the browser.
            declare
               R : constant String := Fact_Name (Runtime);
            begin
               Line (T, R & ".Board = ""rpi_pico""");
               Line (T, R & ".XOSC_Frequency = 12000000");
               Line (T, R & ".PLL_Sys_Reference_Div = 1");
               Line (T, R & ".PLL_Sys_VCO_Multiple = 125");
               Line (T, R & ".PLL_Sys_Post_Div_1 = 6");
               Line (T, R & ".PLL_Sys_Post_Div_2 = 2");
               Line (T, R & ".Max_CPUs = 1");
               if Atomic then
                  Line (T, "atomic.Backend = ""armv6m""");
               end if;
               if Cortex then
                  Line (T, "cortex_m.core = ""m0p""");
               end if;
            end;
         when Uno =>
            Line (T, "avrada_rts.AVR_MCU = ""atmega328p""");
         when ESP32C3 =>
            null;
      end case;
      Line (T);
      Line (T, "[[depends-on]]");
      Depends (T, Crate (P), "*");
      Depends (T, HAL, Range_Own);
      if Tasks_Here then
         Depends (T, "machine_tasking", Range_Own);
      end if;
      case B is
         when Pico    => Depends (T, Fact_Name (Runtime), "=" & Fact_Version (Runtime));
         when Uno     => Depends (T, "avrada_rts", AVR_RTS);
         when ESP32C3 => null;
      end case;
      if B = ESP32C3 then
         Depends (T, "gnat_native", Native);
      else
         Depends (T, Fact_Name (Compiler), "=" & Fact_Version (Compiler));
      end if;
      Depends (T, "gprbuild", GPRbuild);
      For_Crates (P, Only_Here'Access);
      Line (T);
      Line (T, "[[pins]]");
      Line (T, Crate (P) & " = { path = ""../.."" }");
      Pin (T, HAL, "../../");
      if Tasks_Here then
         Pin (T, "machine_tasking", "../../");
      end if;
      if B = Uno then
         Pin (T, "avrada_rts", "../../");
      end if;
      For_Crates (P, Pin_Here'Access);
      if Missing /= "" then
         Line (T);
         Line (T, "# Not supported here: " & To_String (Missing));
      end if;
      return To_String (T);
   end Board_Manifest;

   function Board_Project (P : Project; B : Boards) return String is
      T    : Text;
      Name : constant String := Unit (P, B);

      procedure Only_Here (Crate, Version : String; On : Board_Set) is
         pragma Unreferenced (Version);
      begin
         if On (B) and then not On_All (P, On) then
            Line (T, "with """ & Crate & ".gpr"";");
         end if;
      end Only_Here;
   begin
      Line (T, "--  Written by the Ada Machine IDE. Once edited by hand it stays as it is.");
      if B = ESP32C3 then
         Line (T, "--  Ada Machine cannot link programs for the ESP32-C3 yet. The compiler of your computer stands in for the");
         Line (T, "--  board's: it checks all sources against the same crates, but there is no image and no board's runtime.");
      end if;
      Line (T, "with """ & Crate (P) & ".gpr"";");
      Line (T, "with """ & Fact (P, B, "hal") & ".gpr"";");
      if B = ESP32C3 and then not Tasking (P) then
         Line (T, "with ""machine_tasking.gpr"";");
      end if;
      case B is
         when Pico =>
            Line (T, "with ""runtime_build.gpr"";");
            if Tasking (P) then
               Line (T, "with ""ravenscar_build.gpr"";");
            end if;
         when Uno =>
            Line (T, "with ""avrada_rts.gpr"";");
            Line (T, "with ""avr_tool_options.gpr"";");
         when ESP32C3 =>
            null;
      end case;
      For_Crates (P, Only_Here'Access);
      Line (T);
      Line (T, "project " & Name & " is");
      if B /= ESP32C3 then
         declare
            RTS : constant String := (if B = Pico then "Runtime_Build" else "AVRAda_RTS");
         begin
            Line (T, "   for Target use " & RTS & "'Target;");
            Line (T, "   for Runtime (""Ada"") use " & RTS & "'Runtime (""Ada"");");
         end;
      end if;
      Line (T, "   for Source_Dirs use (" & Unit (P) & ".Sources, ""."");        --  this folder has the board's own package Board");
      Line (T, "   for Object_Dir use ""obj"";");
      Line (T, "   for Create_Missing_Dirs use ""True"";");
      if Has_Image (P, B) then
         Line (T, "   for Exec_Dir use ""bin"";");
         Line (T, "   for Main use (""" & Main (P) & """);");
      end if;
      Line (T);
      if B /= Pico or else Has_Image (P, B) then
         Line (T, "   package Builder is");
         if Has_Image (P, B) then
            Line (T, "      for Executable (""" & Main (P) & """) use """ & Crate (P) & ".elf"";");
         end if;
         if B = Uno then
            Line (T, "      --  32 KB of flash: all crates are compiled for size and without run-time checks");
            Line (T, "      for Global_Compilation_Switches (""Ada"") use (""-Os"", ""-gnatp"", ""-mmcu="" & AVR_Tool_Options.MCU);");
         elsif B = ESP32C3 then
            Line (T, "      for Global_Configuration_Pragmas use ""jorvik.adc"";");
         end if;
         Line (T, "   end Builder;");
         Line (T);
      end if;
      Line (T, "   package Compiler is");
      Line (T, "      for Default_Switches (""Ada"") use " & Unit (P) & ".Ada_Switches"
               & (if B = Pico then " & (""-Os"");" else ";"));
      Line (T, "   end Compiler;");
      if Has_Image (P, B) then
         Line (T);
         Line (T, "   package Linker is");
         Line (T, "      --  They name the linker script");
         Line (T, "      for Default_Switches (""Ada"") use "
                  & (if B = Pico then "Runtime_Build" else "AVR_Tool_Options") & ".Linker_Switches;");
         Line (T, "   end Linker;");
      end if;
      Line (T, "end " & Name & ";");
      return To_String (T);
   end Board_Project;

end Manifests;
