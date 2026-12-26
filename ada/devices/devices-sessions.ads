--  SPDX-License-Identifier: AGPL-3.0-or-later
private with Ada.Containers.Ordered_Maps;

private generic
   type Session is limited private;
   type Session_Access is access Session;
package Devices.Sessions is
   --  Uploads and connections that are open at the same time, by number: JavaScript cannot hold an access value, so it
   --  gets the number. Devices.STK500, Devices.Picoboot and Devices.Monitor each have an instance.

   function Add (S : not null Session_Access) return Positive;
   --  The number of S from now on. S belongs to this package afterwards and is freed by Forget.

   function Get (Id : Natural) return not null Session_Access;    --  Constraint_Error if there is none
   --  Not to be used after Forget (Id)

   procedure Forget (Id : Natural);
   --  Frees the session with its containers, but nothing that its access components point to. Constraint_Error if there
   --  is none.

private

   package Maps is new Ada.Containers.Ordered_Maps (Positive, Session_Access);
   All_Sessions : Maps.Map;
   Last : Natural := 0;                         --  the number given last; none is given twice

end Devices.Sessions;
