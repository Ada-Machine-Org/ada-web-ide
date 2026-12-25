--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Unchecked_Deallocation;

package body Growing is

   procedure Free is new Ada.Unchecked_Deallocation (Elements, Elements_Access);

   procedure Append (L : in out List; E : Element) is
   begin
      if L.Count = L.Data'Length then
         Reserve (L, 2 * L.Count);
      end if;
      L.Data (L.Count) := E;
      L.Count := L.Count + 1;
   end Append;

   procedure Reserve (L : in out List; Room : Natural) is
      Old : Elements_Access := L.Data;
   begin
      if Room > Old'Length then
         L.Data := new Elements (0 .. Room - 1);
         for I in 0 .. L.Count - 1 loop
            L.Data (I) := Old (I);
         end loop;
         Free (Old);
      end if;
   end Reserve;

   procedure Clear (L : in out List) is
   begin
      L.Count := 0;
   end Clear;

   procedure Free (L : in out List) is
   begin
      Free (L.Data);
      L.Count := 0;
   end Free;

end Growing;
