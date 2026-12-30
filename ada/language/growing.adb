--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Deallocation;

package body Growing with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors
   pragma Unevaluated_Use_Of_Old (Allow);

   procedure Free is new Ada.Unchecked_Deallocation (Elements, Elements_Access);

   function Has_Room (L : List) return Boolean is (L.Data /= null and then L.Count <= L.Data'Last)
     with Inline;

   --  Doubles the room, so that appending n elements copies fewer than 2 * n in all, and puts E behind the last one.
   --  Count stays. All of the new room is filled with E, so that no element is ever without a value. E may be an
   --  element of L itself, passed by reference: after Free it must not be read again.
   procedure Grow (L : in out List; E : Element)
   with
     Always_Terminates,
     Pre  => Is_Valid (L) and then L.Count < Max_Count,
     Post =>
       Is_Valid (L)
         and then Has_Room (L)
         and then L.Count = L.Count'Old
         and then L.Data (L.Count) = E
         and then (for all I in 0 .. L.Count - 1 => L.Data (I) = Model (L)'Old (I))
   is
      Room : constant Positive := Integer'Max (64, 2 * L.Count);
      Data : constant Elements_Access := new Elements'(0 .. Room - 1 => E);
   begin
      if L.Data /= null then
         Data (0 .. L.Count - 1) := L.Data (0 .. L.Count - 1);
         Free (L.Data);
      end if;
      L.Data := Data;
   end Grow;

   procedure Append (L : in out List; E : Element) is
   begin
      if not Has_Room (L) then
         Grow (L, E);
      else
         L.Data (L.Count) := E;
      end if;
      L.Count := L.Count + 1;
   end Append;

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
