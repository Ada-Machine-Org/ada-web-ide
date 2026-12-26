--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

--  ada-machine.lock: which releases of the crates from Alire a project was made with, so that others load the same
--  sources. The file is a JSON object { note, crates }. Its releases are planned by ada/alire, whose Releases and
--  Origins describe their members; here they are only written down, and checked when they come back. Called by
--  Delivery.
package Locks is

   File : constant String := "ada-machine.lock";
   --  Its path, from the folder of the project. src/platform/delivery.js has the same name as LOCK.

   function Text (Releases : JSON.Value) return String;
   --  Releases as in ada/alire. One line for each, so that a version control system shows what changed.

   function Read (Text : String) return JSON.Value;
   --  The releases in a file that anybody may have written, as an array. The page loads sources from the addresses in
   --  it, and says that it asks GitHub: whatever names another place, or several, is left out, and a damaged file holds
   --  nothing. One release for each crate: the first one counts.

end Locks;
