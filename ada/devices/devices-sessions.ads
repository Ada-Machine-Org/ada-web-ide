--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Uploads and connections that are open at the same time, by number.
private with Ada.Containers.Ordered_Maps;

private generic
   type Session is limited private;
   type Session_Access is access Session;
package Devices.Sessions is

   function Add (S : not null Session_Access) return Positive;
   function Get (Id : Natural) return not null Session_Access;    --  Constraint_Error if there is none
   procedure Forget (Id : Natural);                               --  likewise

private

   package Maps is new Ada.Containers.Ordered_Maps (Positive, Session_Access);
   All_Sessions : Maps.Map;
   Last : Natural := 0;

end Devices.Sessions;
