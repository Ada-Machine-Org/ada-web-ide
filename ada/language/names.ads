--  SPDX-License-Identifier: AGPL-3.0-or-later

--  Every spelling has one number, so that names are compared as numbers. Numbers stay
--  valid for as long as the module lives.
package Names is

   type Name is range 0 .. 2**31 - 1;
   Nameless : constant Name := 0;

   function Name_Of (S : String) return Name;  --  the spelling as it is
   function Image (N : Name) return String;

   function Is_Below (N, Parent : Name) return Boolean;  --  does N start with Parent and a dot?
   function Parent (N : Name) return Name;  --  A.B of A.B.C, Nameless of A
   function Child (N, Simple : Name) return Name;  --  N.Simple
   function First_Part (N : Name) return Name;  --  A of A.B.C

end Names;
