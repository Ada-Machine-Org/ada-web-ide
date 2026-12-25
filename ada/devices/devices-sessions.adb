--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Unchecked_Deallocation;

package body Devices.Sessions is

   procedure Free is new Ada.Unchecked_Deallocation (Session, Session_Access);

   function Add (S : not null Session_Access) return Positive is
   begin
      Last := Last + 1;
      All_Sessions.Insert (Last, S);
      return Last;
   end Add;

   function Get (Id : Natural) return not null Session_Access is
   begin
      if Id = 0 or else not All_Sessions.Contains (Id) then
         raise Constraint_Error with "no session" & Id'Image;
      end if;
      return All_Sessions (Id);
   end Get;

   procedure Forget (Id : Natural) is
      S : Session_Access;
   begin
      if Id > 0 and then All_Sessions.Contains (Id) then
         S := All_Sessions (Id);
         All_Sessions.Delete (Id);
         Free (S);
      end if;
   end Forget;

end Devices.Sessions;
