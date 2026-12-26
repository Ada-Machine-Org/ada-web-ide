--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The files Alire writes for a crate before it is built: package <Crate>_Config and project <crate>_config.gpr.
--  What is written into them is Apache-2.0 WITH LLVM-exception, see LICENSING.md.

with JSON;

package Config is

   Error : exception;

   --  Values: { NAME: value } given by the crates that use this one; they replace the defaults
   function Ada_Package (Release, Values, System : JSON.Value) return String;
   function Project (Release, Values, System : JSON.Value) return String;

end Config;
