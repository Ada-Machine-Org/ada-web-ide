--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

--  From the list of files of a crate and its project files to the Ada units the compiler gets.
--  Alire calls it for "plan", which is about one release of a solution. It does by itself what gprbuild would do to
--  find the sources, because the browser runs the compiler without project files. A crate that chooses its sources in a
--  way this cannot follow is refused with the reason.
package Sources is

   function Plan (Release, Releases, System, Tree, Files, Taken : JSON.Value) return JSON.Value;
   --  Release, Releases: from package Releases; Releases are all of the solution, because they may set values for
   --  each other.
   --  Tree: [{ path, sha, size, type }], the files of the repository as GitHub lists them; type is "blob" for a file
   --  and "commit" for a submodule.  Files: { path: text }, those read so far.  Paths count from the top of the
   --  repository. Taken: { file: crate }, names of files other crates already have.
   --  Answers { need: [path] }, { refuse: reason } or
   --  { files: [{ path, file, sha, size }], generated: { file: text }, switches: [switch], notes: [sentence] }:
   --    need       project files whose text has to be in Files before asking again
   --    refuse     made to follow "cannot be compiled here:"
   --    file       the name GNAT expects for the unit, which may differ from the one in the crate
   --    generated  <crate>_config.ads, if the crate has one
   --    switches   those for the version of Ada, the encoding and preprocessor symbols; others are dropped
   --    notes      what the person should know, though the crate can be used

   Max_Files : constant := 600;
   Max_Bytes : constant := 6_000_000;
   --  A crate with more sources than this is refused as too large for the browser

end Sources;
