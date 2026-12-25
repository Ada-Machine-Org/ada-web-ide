--  SPDX-License-Identifier: AGPL-3.0-or-later
--  From the list of files of a crate and its project files to the Ada units the compiler gets.

with JSON;

package Sources is

   --  Release, Releases: from package Releases; Releases are all of the solution, because they may set values for
   --  each other.
   --  Tree: [{ path, sha, size, type }], the files of the repository.  Files: { path: text }, those read so far.
   --  Taken: { file: crate }, names of files other crates already have.
   --  Answers { need: [path] }, { refuse: reason } or
   --  { files: [{ path, file, sha, size }], generated: { file: text }, switches: [switch], notes: [sentence] }.
   --  "file" is the name GNAT expects for the unit, which may differ from the one in the crate.
   function Plan (Release, Releases, System, Tree, Files, Taken : JSON.Value) return JSON.Value;

   Max_Files : constant := 600;
   Max_Bytes : constant := 6_000_000;

end Sources;
