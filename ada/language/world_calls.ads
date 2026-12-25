--  SPDX-License-Identifier: AGPL-3.0-or-later

--  The calls from the page about texts and worlds. A text has a slot, a world a number;
--  the page says when it drops them.
with JSON;

package World_Calls is

   function Is_Call (Name : String) return Boolean;
   function Handle (Name : String; Args : JSON.Value; Text : String) return JSON.Value;  --  numbers go to Output

end World_Calls;
