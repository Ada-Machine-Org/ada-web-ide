--  SPDX-License-Identifier: AGPL-3.0-or-later
--  A .zip file with files stored as they are.

with Bridge;
with JSON;

package Archives is

   --  Files: path => text. Folder is put before each path.
   function Zip (Files : JSON.Value; Folder : String) return Bridge.Bytes;

end Archives;
