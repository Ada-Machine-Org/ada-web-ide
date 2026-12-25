--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Cuts an Ada source into its declarations, so that two versions can be compared by name instead of by place.
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package Storage.Declarations is

   --  The parts cover the text without a gap, each from the start of a line. Context clauses, the head of the unit,
   --  "private" and each declaration directly inside it are parts; so is everything from the unit's "begin" on.
   type Part is record
      First : Positive;
      Last  : Natural;
      Key   : Unbounded_String;       --  what identifies it in another version of the same text
      Name  : Unbounded_String;       --  for people
   end record;
   package Part_Vectors is new Ada.Containers.Vectors (Positive, Part);

   --  Known is False if the text does not have the shape of a unit; then it can only be compared by lines.
   procedure Cut (Text : String; Parts : out Part_Vectors.Vector; Known : out Boolean);

end Storage.Declarations;
