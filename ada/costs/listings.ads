--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with JSON;
with Program_Image;

--  The instructions of a stretch of a program, with what a reader needs beside them: the source line each comes from,
--  and names for the addresses in them. The page shows it as the disassembly view (src/ui/disassembly.js).
--
--  Decoder makes the text, Debug_Lines knows the lines, Program_Image and Chip_Registers the names. All must be loaded
--  before.
package Listings with SPARK_Mode => Off is

   package Number_Vectors is new Ada.Containers.Vectors (Natural, Natural);

   --  The rows for First .. Last, which should be a whole subprogram: names for addresses that are put together by
   --  several instructions are only right then. Title: its name for people. The header of package Costs describes the
   --  answer.
   function Describe (First, Last : Program_Image.Word; Title : String) return JSON.Value;

end Listings;
