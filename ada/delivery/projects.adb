--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Strings.Fixed;
with Long_Texts;

package body Projects is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";

   Longest : constant := 48;                    --  Alire allows 64 characters, and the board's name follows

   procedure Line (T : in out Text; S : String := "") is
   begin
      Append (T, S & ASCII.LF);
   end Line;

   function Id (B : Boards) return String is (To_Lower (B'Image));

   function Is_Own (Crate : String) return Boolean is
     (Crate in "machine" | "machine_blocking" | "machine_async" | "machine_regmap" | "machine_tasking" | "bme280" | "time_rng_target"
        | "rp2040_hal" | "atmega328p_hal" | "esp32c3_hal" | "rp2040_pac" | "atmega328p_pac" | "esp32c3_pac" | "avrada_rts");

   --  Alire wants at least three characters. A crate cannot depend on another one of its own name,
   --  and two project files of one name cannot be loaded together. Name is in lower case.
   function Is_Taken (P : Project; Name : String) return Boolean is
      Found : Boolean := Name'Length < 3 or else Is_Own (Name)
        or else Name in "gnat" | "gprbuild" | "project" | "extends" | "external" | "external_as_list" | "runtime_build" | "ravenscar_build"
                      | "target_options" | "avr_tool_options";

      procedure Compare (Crate, Version : String; On : Board_Set) is
         pragma Unreferenced (Version, On);
      begin
         Found := Found or else Crate = Name;
      end Compare;
   begin
      For_Crates (P, Compare'Access);
      return Found or else (Name'Length > 5 and then Name (Name'First .. Name'First + 4) = "gnat_");
   end Is_Taken;

   --  Cutting may leave a "_" at the end, which no Ada identifier may have.
   function Unit (P : Project) return String is
      Full : constant String := Title (P);
      Last : Natural := Natural'Min (Full'Last, Full'First + Longest - 1);
   begin
      while Last > Full'First and then Full (Last) = '_' loop
         Last := Last - 1;
      end loop;
      return Full (Full'First .. Last) & (if Is_Taken (P, To_Lower (Full (Full'First .. Last))) then "_App" else "");
   end Unit;

   function Crate (P : Project) return String is (To_Lower (Unit (P)));
   function Crate (P : Project; B : Boards) return String is (Crate (P) & "_" & Id (B));

   function Unit (P : Project; B : Boards) return String is
      Name : String := Id (B);
   begin
      Name (Name'First) := To_Upper (Name (Name'First));
      return Unit (P) & "_" & Name;
   end Unit;

   function Main (P : Project) return String is
      Docs : constant JSON.Value := P.Get ("docs");
      Own  : constant String := To_Lower (Title (P));

      function Has (Name : String) return Boolean is (for some I in 1 .. Docs.Length => Docs.Item (I).Str = Name & "#body");
   begin
      return (if Has ("main") then "main.adb" elsif Has (Own) then Own & ".adb" else "");
   end Main;

   function Selected (P : Project) return Board_Set is
      Targets : constant JSON.Value := P.Get ("targets");
   begin
      return S : Board_Set := [others => False] do
         for I in 1 .. Targets.Length loop
            S (Boards'Value (Long_Texts.Start (Targets.Item (I).Str ("id")))) := True;
         end loop;
      end return;
   end Selected;

   function Fact (P : Project; B : Boards; Name : String) return String is
      Targets : constant JSON.Value := P.Get ("targets");
   begin
      for I in 1 .. Targets.Length loop
         if Targets.Item (I).Str ("id") = Id (B) then
            return Targets.Item (I).Str (Name);
         end if;
      end loop;
      raise Constraint_Error with Id (B) & " is not a target of the project";
   end Fact;

   function Fact_Name (S : String) return String is
      Space : constant Natural := Ada.Strings.Fixed.Index (S, " ");
   begin
      return (if Space = 0 then S else S (S'First .. Space - 1));
   end Fact_Name;

   function Fact_Version (S : String) return String is (S (S'First + Fact_Name (S)'Length + 1 .. S'Last));

   procedure For_Crates (P : Project; Visit : not null access procedure (Name, Version : String; On : Board_Set)) is
      Crates : constant JSON.Value := P.Get ("crates");
   begin
      for I in 1 .. Crates.Length loop
         declare
            C    : constant JSON.Value := Crates.Item (I);
            Only : constant JSON.Value := C.Get ("only");
            On   : Board_Set := Selected (P);
         begin
            if not Only.Is_Null then
               for B in Boards loop
                  On (B) := On (B) and then (for some K in 1 .. Only.Length => Only.Item (K).Str = Id (B));
               end loop;
            end if;
            Visit (C.Str ("name"), C.Str ("version"), On);
         end;
      end loop;
   end For_Crates;

end Projects;
