--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;
with Worlds;
use Worlds;

--  The subprograms and tasks that a project declares, for the costs of each (src/platform/costs.js). World_Calls
--  passes the calls "keys" and "declared" on.
--
--  Each has a key, made of its name and the types of its parameters and result: "climate.measure (celsius) boolean".
--  A key stays the same while other parts of the source change. If there are several with the same one, the later ones
--  get " #2" and so on. A body has the key of its declaration, also in blocks, where Worlds does not link the two.
package Subprogram_Keys is

   --  For the units in these slots: [[key, name], ...], the name from the unit down as it is written, for each symbol.
   --  The symbols go to Output.Numbers in the same order, slot and symbol of each.
   function Keys (W : World; Slots : JSON.Value) return JSON.Value;

   --  Where they are declared, for the module costs: [{ key, name, instance, task, places }], one for each key. The
   --  name is in lower case. places: [{ file, first, last }] of the declaration and the body, as they were compiled:
   --  the path of the file, and the lines where the declaration begins and where its name stands.
   --  Files are [[slot, file, bytes], ...]: the files that the units were compiled from, which have the same tokens as
   --  the units but another layout, and whose texts follow each other in Texts.
   --  Units without a file are left out.
   function Declared (W : World; Slots, Files : JSON.Value; Texts : String) return JSON.Value;

end Subprogram_Keys;
