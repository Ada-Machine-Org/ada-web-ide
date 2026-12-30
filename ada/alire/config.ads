--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  The files Alire writes for a crate before it is built: package <Crate>_Config and project <crate>_config.gpr.
--  Package Sources needs them: the Ada package is compiled with the crate, the project file is only read, because the
--  crate's own project file may refer to it.
--  What is written into them is Apache-2.0 WITH LLVM-exception, see LICENSING.md.
--
--  For both functions:
--    Release  from package Releases; its "config" has the crate's settings with their types and defaults
--    Values   { NAME: value } given by the crates that use this one; they replace the defaults. Upper and lower case
--             do not matter in the names.
--    System   see Releases.Default_System
--  The build profile is always "release".
package Config is

   --  A setting has no value, one of the wrong type or of an unknown type, or one that its enumeration does not have.
   --  Also for a whole number, a setting's or one of its bounds, with a fraction or from 9.0e15 on: numbers arrive as
   --  Long_Float, which does not hold all larger ones exactly. The message is made to follow "cannot be compiled
   --  here:". Whether a number is within the bounds that its setting gives is not checked.
   Error : exception;

   --  The text of <crate>_config.ads
   function Ada_Package (Release, Values, System : JSON.Value) return String;

   --  The text of <crate>_config.gpr. Numbers and Booleans are strings there, because project files have nothing else.
   function Project (Release, Values, System : JSON.Value) return String;

end Config;
