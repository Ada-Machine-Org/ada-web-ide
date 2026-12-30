--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  A .zip file with files stored as they are, in memory. Called by Delivery for its call "zip".
--  The format is that of PKWARE's APPNOTE.TXT (.ZIP File Format Specification), without compression and without ZIP64.
package Archives is

   --  Files: path => text. Folder is put before each path, with a "/" in between.
   --  The files keep their order. Paths and texts are UTF-8. The same arguments always give the same bytes, because all
   --  files get a fixed date. The format has room for 65,535 files and 4 GB; this is not checked.
   function Zip (Files : JSON.Value; Folder : String) return Bridge.Bytes;

end Archives;
