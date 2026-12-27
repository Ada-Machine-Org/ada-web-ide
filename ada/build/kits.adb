--  SPDX-License-Identifier: AGPL-3.0-or-later
with Long_Texts;
with Texts;

package body Kits is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   Descriptions : array (Kit) of JSON.Value;

   function Name (K : Kit) return String is
     (case K is
         when Pico         => "pico",
         when Pico_Tasking => "pico-tasking",
         when Uno          => "uno",
         when Esp32c3      => "esp32c3");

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
         if Descriptions (K).Str ("board") = Target
           and then Profile = (if Has_Tasks (K) then "light-tasking" else "light")
         then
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

   procedure Describe
     (K : Kit; Board, Triple, CPU, Features, Flags, Runtime_Flags : String; Stack : Natural; Link, Start, Libs : String)
   is
      D : constant JSON.Value := JSON.New_Object;
   begin
      D.Set ("board", Board);
      if Has_Tasks (K) then
         D.Set ("tasks", True);
      end if;
      D.Set ("triple", Triple);
      D.Set ("cpu", CPU);
      if Features /= "" then
         D.Set ("features", List (Features));
      end if;
      D.Set ("flags", List (Flags));
      D.Set ("rtsFlags", List (Runtime_Flags));
      if Stack > 0 then
         D.Set ("stack", Stack);
      end if;
      D.Set ("link", List (Link));
      D.Set ("start", List (Start));
      D.Set ("libs", List (Libs));
      Descriptions (K) := D;
   end Describe;

   --  32-bit loads and stores are atomic on this core, which LLVM assumes only when told so.
   --  The stack is what common-ROM.ld reserves for the main program. No exceptions are propagated, so nothing calls the
   --  two symbols that are set to 0.
   procedure Describe_Pico (K : Kit; More_Link, More_Libs : String) is
   begin
      Describe
        (K,
         Board         => "pico",
         Triple        => "thumbv6m-none-eabi",
         CPU           => "cortex-m0plus",
         Features      => "-matomics-32",
         Flags         => "-Os",
         Runtime_Flags => "-O2 -gnatp -gnatn2",
         Stack         => 2048,
         Link          =>
           "-L/ld -T/ld/common-ROM.ld --defsym=__aeabi_unwind_cpp_pr0=0 --defsym=__aeabi_unwind_cpp_pr1=0" & More_Link,
         Start         => "/ld/start-rom.o /ld/boot2-w25qxx.o",
         Libs          => More_Libs & "/ld/libgnat.a /ld/libgcc.a /ld/libc.a");
   end Describe_Pico;

begin
   Describe_Pico (Pico, "", "");

   --  The library for tasks comes first, because it replaces a few parts of the plain one.
   Describe_Pico
     (Pico_Tasking, " --undefined=first_thread_table --undefined=__gnat_running_thread_table", "/ld/libgnarl.a ");

   Describe
     (Uno,
      Board         => "uno",
      Triple        => "avr",
      CPU           => "atmega328p",
      Features      => "",
      Flags         => "-Os -gnatp -gnatec=/rts/gnat.adc",
      Runtime_Flags => "-Os -gnatp -gnatVn -gnatn2 -gnateDMCU=atmega328p -gnatec=/rts/gnat.adc",
      Stack         => 0,
      Link          => "-T/ld/avr5.ld",
      Start         => "/ld/crtatmega328p.o /ld/ada_u32_img.o /ld/sei.o",
      Libs          => "/ld/libgnat.a /ld/libgcc.a /ld/libc.a /ld/libm.a /ld/libatmega328p.a");

   --  The boot ROM loads the whole program into RAM (experiments/esp32c3). The core has no atomic instructions; plain
   --  loads and stores are atomic there.
   Describe
     (Esp32c3,
      Board         => "esp32c3",
      Triple        => "riscv32-unknown-none-elf",
      CPU           => "generic-rv32",
      Features      => "-mm -mc -mforced-atomics",
      Flags         => "-Os",
      Runtime_Flags => "-O2 -gnatp -gnatn2",
      Stack         => 8192,
      Link          => "-T/ld/esp32c3-ram.ld",
      Start         => "/ld/start.o",
      Libs          => "/ld/libgnat.a /ld/libgcc.a");
end Kits;
