--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
with Growing;
with Plans;
use Plans;
with Projects;
use Projects;

--  What the page offers to do about a problem. Used like Refactorings, but the offers are made first, from the
--  analysis that the page shows, and only the one that is chosen becomes a plan.
--
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.
package Quick_Fixes is

   --  What Text is depends on Kind: the unit to add or to remove, the name to write instead, or nothing.
   type Kinds is (Add_With, Remove_With, Change_Name, Add_Procedure, Add_Body, Remove_Declaration);
   type Offer is record
      Kind  : Kinds;
      Title : Ada.Strings.Unbounded.Unbounded_String;
      Text  : Ada.Strings.Unbounded.Unbounded_String;
   end record;
   package Offer_Lists is new Growing (Offer);

   --  Adds the offers for problem number Index of a document to List. There may be none.
   procedure Find_Offers (A : Analysis; Doc, Index : Natural; List : in out Offer_Lists.List);

   --  Does what offer O for X says. Doc is the number in P.Base of the document, whose text has to be the one that X
   --  was found in.
   procedure Fix (P : in out Plan; Doc : Natural; X : Projects.Problem; O : Offer);

end Quick_Fixes;
