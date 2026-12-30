--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON.Files;
with Long_Texts;
with Texts;

package body Kits is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   Descriptions : array (Kit) of JSON.Value;

   function Name (K : Kit) return String is
     (case K is
         when Pico             => "pico",
         when Pico_Tasking     => "pico-tasking",
         when Pico_Embedded    => "pico-embedded",
         when Uno              => "uno",
         when Esp32c3          => "esp32c3",
         when Esp32c3_Tasking  => "esp32c3-tasking",
         when Esp32c3_Embedded => "esp32c3-embedded");

   function Profile (K : Kit) return String is
     (case K is
         when Pico | Uno | Esp32c3             => "light",
         when Pico_Tasking | Esp32c3_Tasking   => "light-tasking",
         when Pico_Embedded | Esp32c3_Embedded => "embedded");

   function Named (Name : String) return Kit is
   begin
      for K in Kit loop
         if Kits.Name (K) = Name then
            return K;
         end if;
      end loop;
      raise Constraint_Error with "no kit " & Name;
   end Named;

   function Kit_For (Target, Profile : String) return JSON.Value is
   begin
      for K in Kit loop
         if Descriptions (K).Str ("board") = Target and then Profile = Kits.Profile (K) then
            return JSON."+" (Name (K));
         end if;
      end loop;
      return JSON.Null_Value;
   end Kit_For;

   function Description (K : Kit) return JSON.Value is (Descriptions (K));

   function All_Kits return JSON.Value is
   begin
      return All_Of_Them : constant JSON.Value := JSON.New_Object do
         for K in Kit loop
            All_Of_Them.Set (Name (K), Descriptions (K));
         end loop;
      end return;
   end All_Kits;

   procedure Append_All (To, From : JSON.Value) is
   begin
      for I in 1 .. From.Length loop
         To.Append (From.Item (I));
      end loop;
   end Append_All;

   function List (Words : String) return JSON.Value is
      From : Integer := Words'First;
      Next : Natural;
   begin
      return L : constant JSON.Value := JSON.New_Array do
         while From <= Words'Last loop
            Next := Texts.Find (Words, " ", From);
            if Next = 0 then
               Next := Words'Last + 1;
            end if;
            L.Append (JSON."+" (Words (From .. Next - 1)));
            From := Next + 1;
         end loop;
      end return;
   end List;

   function Compiler_Arguments (K, Flags : JSON.Value; Path : String; More : JSON.Value) return JSON.Value is
   begin
      return L : constant JSON.Value := JSON.New_Array do
         L.Append (JSON."+" ("--target=" & K.Str ("triple")));
         L.Append (JSON."+" ("-mcpu=" & K.Str ("cpu")));
         Append_All (L, K.Get ("features"));
         Append_All (L, List ("-c -emit-llvm"));
         Append_All (L, Flags);
         Append_All (L, List ("-nostdinc -I/app"));
         Append_All (L, More);
         Append_All (L, List ("-I/lib -I/rts"));
         L.Append (JSON."+" (Path));
      end return;
   end Compiler_Arguments;

   --  Every kit has the settings that its runtime comes with. Sizes for the linker script are among the options of the
   --  linker; experiments/runtimes/pack.mjs checks that they are those of the runtime.
   procedure Describe
     (K       : Kit;
      Board   : String;
      Runtime : String;
      Triple  : String;
      CPU     : String;
      Options : String;
      Stack   : Natural;
      Link    : String)
   is
      D : constant JSON.Value := JSON.New_Object;
   begin
      D.Set ("board", Board);
      D.Set ("runtime", Runtime);
      if Has_Tasks (K) then
         D.Set ("tasks", True);
      end if;
      D.Set ("triple", Triple);
      D.Set ("cpu", CPU);
      if Options /= "" then
         D.Set ("features", List (Options));
      end if;
      D.Set ("flags", List ("-Os"));
      if Stack > 0 then
         D.Set ("stack", Stack);
      end if;
      D.Set ("link", List ("-L/ld " & Link));
      D.Set ("libs", List ((if Has_Tasks (K) then "/ld/libgnarl.a " else "") & "/ld/libgnat.a"));
      Descriptions (K) := D;
   end Describe;

   --  32-bit loads and stores are atomic on this core, which LLVM assumes only when told so.
   --  The kernel names its table of threads in assembler only, which the linker sees too late. The runtime expects the
   --  tables of exception handlers as with "--target2=rel"; else lld makes a table of addresses that nothing loads.
   procedure Describe_Pico (K : Kit; Runtime : String; Stack : Positive) is
   begin
      Describe
        (K,
         Board   => "pico",
         Runtime => Runtime,
         Triple  => "thumbv6m-none-eabi",
         CPU     => "cortex-m0plus",
         Options => "-matomics-32",
         Stack   => Stack,
         Link    =>
           "-T/ld/rp2040.ld --defsym=__stack_size=" & JSON.Files.Image (JSON."+" (Stack))
           & " --defsym=__heap_reserve=0 --defsym=__flash_size=2048K --defsym=__boot2=__boot2_w25q080_div2"
           & (if Has_Tasks (K) then " --undefined=first_thread_table --undefined=__gnat_running_thread_table" else "")
           & (if Profile (K) = "embedded" then " --target2=rel" else ""));
   end Describe_Pico;

   --  The boot ROM loads the whole program into RAM (experiments/esp32c3). The core has no atomic instructions; the
   --  runtime has routines instead.
   procedure Describe_ESP32C3 (K : Kit; Runtime : String; Stack : Positive; More_Link : String := "") is
   begin
      Describe
        (K,
         Board   => "esp32c3",
         Runtime => Runtime,
         Triple  => "riscv32-none-elf",
         CPU     => "generic-rv32",
         Options => "-march=rv32imc_zicsr -mabi=ilp32 -mforced-atomics",
         Stack   => Stack,
         Link    =>
           "-T/ld/esp32c3-ram.ld --defsym=__stack_size=" & JSON.Files.Image (JSON."+" (Stack))
           & " --defsym=__heap_reserve=0 --defsym=__flash_size=4M" & More_Link);
   end Describe_ESP32C3;

begin
   Describe_Pico (Pico, "light_rp2040", 4096);
   Describe_Pico (Pico_Tasking, "light_tasking_rp2040", 4096);
   Describe_Pico (Pico_Embedded, "embedded_rp2040", 8192);

   --  The stack gets what is left of the RAM, at least a quarter of it.
   Describe
     (Uno,
      Board   => "uno",
      Runtime => "light_avr",
      Triple  => "avr",
      CPU     => "atmega328p",
      Options => "",
      Stack   => 0,
      Link    => "-T/ld/avr.ld --defsym=__stack_size=0 --defsym=__heap_reserve=0");

   Describe_ESP32C3 (Esp32c3, "light_esp32c3", 4096);
   Describe_ESP32C3 (Esp32c3_Tasking, "light_tasking_esp32c3", 4096);
   Describe_ESP32C3 (Esp32c3_Embedded, "embedded_esp32c3", 8192, " --eh-frame-hdr -T/ld/eh-frame-symbols.ld");
end Kits;
