--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  What the browser can build for: a board with one runtime. Each has its own library, <name>.pack.gz in compiler/.
--  Plans takes everything about the compiler, the binder and the linker for a board from here; the page gets the same
--  as KITS in src/compiler/driver.js, with which experiments/ and tools/ make the libraries.
package Kits is

   type Kit is (Pico, Pico_Tasking, Pico_Embedded, Uno, Esp32c3, Esp32c3_Tasking, Esp32c3_Embedded);

   --  "pico-tasking"
   function Name (K : Kit) return String;

   --  Constraint_Error if there is none of this name
   function Named (Name : String) return Kit;

   --  The runtime profile: light, light-tasking or embedded
   function Profile (K : Kit) return String;

   function Has_Tasks (K : Kit) return Boolean is (Profile (K) /= "light");

   --  The name of the kit for a target of the IDE under a runtime profile, or null: the compiler has no runtime for the
   --  others yet.
   function Kit_For (Target, Profile : String) return JSON.Value;

   --  An object that must not be changed, with the members
   --     board     the target of the IDE
   --     runtime   its crate in ada-machine, in runtimes/leaves
   --     tasks     true if the runtime has them, else missing
   --     triple, cpu, features    what LLVM compiles for; features may be missing
   --     flags     options of the compiler for the program
   --     stack     bytes of stack for the main program; missing if it gets what is left of the RAM
   --     link      options of the linker
   --     libs      libraries, in this order
   function Description (K : Kit) return JSON.Value;

   --  { name: description }
   function All_Kits return JSON.Value;

   --  Arguments that compile the file Path to LLVM bitcode. K is a description, More holds options for further folders.
   function Compiler_Arguments (K, Flags : JSON.Value; Path : String; More : JSON.Value) return JSON.Value;

   --  An array of the words in Words, which are separated by one blank
   function List (Words : String) return JSON.Value;

   --  Appends the elements of another array
   procedure Append_All (To, From : JSON.Value);

end Kits;
