--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  A listing as text, for the button "Copy" of the disassembly view (src/ui/disassembly.js).
package Printouts is

   --  Listing: the answer of Listings.Describe. Title and Board: the names of the subprogram and the board, Size and
   --  First: its bytes and its first address, Sources: [{ name, text }] of files that Listing names; lines of other
   --  files are given by file and number only.
   --  The first line tells what it is. Then each group follows after an empty line: its source line behind ";", and one
   --  line for each instruction with address, bytes, instruction and, behind ";", its note.
   function Image
     (Listing : JSON.Value; Title, Board : String; Size : Natural; First : JSON.Number; Sources : JSON.Value) return String;

end Printouts;
