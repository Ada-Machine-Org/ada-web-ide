--  SPDX-License-Identifier: AGPL-3.0-or-later
--  A list that grows and is emptied without giving its memory back. Indexes start at 0, as in the JavaScript version.
generic
   type Element is private;
package Growing is

   type Elements is array (Natural range <>) of aliased Element;
   type Elements_Access is access Elements;

   type List is limited record
      Data  : Elements_Access := new Elements (0 .. 63);
      Count : Natural := 0;
   end record;

   procedure Append (L : in out List; E : Element) with Inline;
   procedure Reserve (L : in out List; Room : Natural);      --  for this many elements
   procedure Clear (L : in out List) with Inline;
   procedure Free (L : in out List);                         --  L must not be used afterwards

end Growing;
