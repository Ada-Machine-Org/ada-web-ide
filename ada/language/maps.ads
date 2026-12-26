--  SPDX-License-Identifier: AGPL-3.0-or-later

--  A small hash table from numbers to numbers. Nothing is ever removed from it alone.

with Interfaces;

package Maps is

   subtype Key is Interfaces.Unsigned_64;  --  0 is not a key

   type Map is limited private;

   Absent : constant := Integer'First;

   function Get (M : Map; K : Key) return Integer;  --  or Absent
   procedure Set (M : in out Map; K : Key; Value : Integer) with Pre => Interfaces."/=" (K, 0);
   procedure Clear (M : in out Map);  --  gives its memory back

   function Pair (A, B : Natural) return Key is (Interfaces."+" (Interfaces.Shift_Left (Key (A), 32), Key (B)));

private

   type Cell is record
      K     : Key := 0;
      Value : Integer := 0;
   end record;
   type Cells is array (Key range <>) of Cell;
   type Cells_Access is access Cells;

   type Map is limited record
      Data  : Cells_Access;  --  2 ** n of them
      Count : Natural := 0;
   end record;

end Maps;
