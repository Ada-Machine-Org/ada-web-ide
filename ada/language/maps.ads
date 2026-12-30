--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Interfaces;

--  A small hash table from numbers to numbers. Units and Worlds find symbols, units and meanings with it; what a value
--  says, often an index into a list, is up to them.
--  Nothing is ever removed from it alone. A map that was only declared is empty.
package Maps is

   --  0 is not a key, because it marks free cells. The precondition of Set says so, but it is not checked at run time:
   --  what is set for 0 is not found again.
   subtype Key is Interfaces.Unsigned_64;

   type Map is limited private;

   Absent : constant := Integer'First;  --  not to be used as a value: Get could not tell the two apart

   --  The value of K, or Absent
   function Get (M : Map; K : Key) return Integer;

   --  Replaces the value that K had
   procedure Set (M : in out Map; K : Key; Value : Integer) with Pre => Interfaces."/=" (K, 0);

   --  Gives its memory back. M is empty then and can be used again.
   procedure Clear (M : in out Map);

   --  A key for two numbers, different for different pairs. Pair (0, 0) is 0 and so not a key.
   function Pair (A, B : Natural) return Key is (Interfaces."+" (Interfaces.Shift_Left (Key (A), 32), Key (B)));

private

   type Cell is record
      K     : Key := 0;
      Value : Integer := 0;
   end record;
   type Cells is array (Key range <>) of Cell;
   type Cells_Access is access Cells;

   type Map is limited record
      Data  : Cells_Access;  --  null, or 2 ** n of them from 0 on, at least half of them free
      Count : Natural := 0;  --  cells in use
   end record;

end Maps;
