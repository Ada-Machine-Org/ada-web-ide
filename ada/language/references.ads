--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Growing;
with Projects;
use Projects;
with Worlds;
use Worlds;

--  Where the names of a project mean the same: "find references" of the page, and the ground on which refactorings
--  stand. Works on an analysis; for a refactoring that has to be a full one, which knows all variants of Board.
package References is

   --  A group: declarations that belong together, each once and as Worlds.Canonical returns it. There is more than one
   --  if a name means something else on each target, as those of Board do.
   subtype Group is Ref_Lists.List;

   function Has (G : Group; R : Ref) return Boolean is (for some I in 0 .. G.Count - 1 => G.Data (I) = R);

   --  Fills G with what token K of a document means, on every target that sees it.
   procedure Read_Symbols (A : Analysis; Doc : Natural; K : Integer; G : in out Group);

   --  The same at a position, in UTF-16 units
   procedure Read_Symbols_At (A : Analysis; Doc : Natural; Position_Unit : Natural; G : in out Group);

   type Occurrence is record
      Doc, Tok       : Natural;
      Is_Declaration : Boolean;
      Is_Write       : Boolean;  --  see below
   end record;
   package Occurrence_Lists is new Growing (Occurrence);

   --  Every place that means one of G, declarations included; by document, there in the order of the text. G grows:
   --  what else is meant at one of these places belongs to it too.
   procedure Find_All (A : Analysis; G : in out Group; List : in out Occurrence_Lists.List);

   --  Is what token K names assigned there, or passed as an out parameter?
   function Is_Write (A : Analysis; Doc, K : Natural) return Boolean;

   --  The parameter that tokens First .. Last are the whole argument for, in the first world that knows. Parameter is
   --  Nothing if they are no such argument.
   type Actual is record
      Parameter : Ref;
      World     : Target_Access;
   end record;
   function Actual_Of (A : Analysis; Doc, First, Last : Natural) return Actual;

end References;
