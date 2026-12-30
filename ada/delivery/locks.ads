--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  ada-machine.lock: which releases of the crates from Alire a project was made with, so that others load the same
--  sources. The file is a JSON object { note, crates }. Its releases are planned by ada/alire, whose Releases and
--  Origins describe their members; here they are only written down, and checked when they come back. Called by
--  Delivery.
package Locks is

   --  The path of the file, from the folder of the project. src/platform/delivery.js has the same name as LOCK.
   File : constant String := "ada-machine.lock";

   --  Releases as in ada/alire. One line for each, so that a version control system shows what changed.
   function Text (Releases : JSON.Value) return String;

   --  The releases in a file that anybody may have written, as an array. The page loads sources from the addresses in
   --  it, and says that it asks GitHub: whatever names another place, or several, is left out, and a damaged file holds
   --  nothing. One release for each crate: the first one counts.
   function Read (Text : String) return JSON.Value;

end Locks;
