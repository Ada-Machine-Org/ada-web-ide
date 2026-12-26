--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Unchecked_Deallocation;

package body Maps is

   use Interfaces;

   procedure Free is new Ada.Unchecked_Deallocation (Cells, Cells_Access);

   function Place (D : Cells; K : Key) return Key is  --  of K, or the free cell where it belongs
      Mask : constant Key := D'Last;
      H    : Key := K * 16#9E37_79B9_7F4A_7C15#;
   begin
      H := Shift_Right (H, 32) and Mask;
      while D (H).K /= 0 and then D (H).K /= K loop
         H := (H + 1) and Mask;
      end loop;
      return H;
   end Place;

   function Get (M : Map; K : Key) return Integer is
   begin
      if M.Data = null then
         return Absent;
      end if;
      declare
         C : Cell renames M.Data (Place (M.Data.all, K));
      begin
         return (if C.K = 0 then Absent else C.Value);
      end;
   end Get;

   procedure Set (M : in out Map; K : Key; Value : Integer) is
      Old : Cells_Access := M.Data;
   begin
      if Old = null then
         M.Data := new Cells (0 .. 15);
      elsif 2 * M.Count >= Old'Length then
         M.Data := new Cells (0 .. 2 * Old'Length - 1);
         for C of Old.all loop
            if C.K /= 0 then
               M.Data (Place (M.Data.all, C.K)) := C;
            end if;
         end loop;
         Free (Old);
      end if;
      declare
         C : Cell renames M.Data (Place (M.Data.all, K));
      begin
         if C.K = 0 then
            M.Count := M.Count + 1;
         end if;
         C := (K, Value);
      end;
   end Set;

   procedure Clear (M : in out Map) is
   begin
      Free (M.Data);
      M.Count := 0;
   end Clear;

end Maps;
