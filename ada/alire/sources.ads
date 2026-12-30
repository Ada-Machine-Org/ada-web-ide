--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  From the list of files of a crate and its project files to the Ada units the compiler gets.
--  Alire calls it for "plan", which is about one release of a solution. It does by itself what gprbuild would do to
--  find the sources, because the browser runs the compiler without project files. A crate that chooses its sources in a
--  way this cannot follow is refused with the reason.
package Sources is

   --  Release, Releases: from package Releases; Releases are all of the solution, because they may set values for
   --  each other.
   --  Tree: [{ path, sha, size, type }], the files of the repository as GitHub and GitLab list them; type is "blob"
   --  for a file and "commit" for a submodule. size may be missing, as GitLab does not give it.  Files: { path: text },
   --  those read so far.  Paths count from the top of the repository. Taken: { file: crate }, names of files other
   --  crates already have.
   --  Answers { need: [path] }, { refuse: reason } or
   --  { files: [{ path, file, sha, size }], generated: { file: text }, switches: [switch], notes: [sentence],
   --  max_bytes }:
   --    need       project files whose text has to be in Files before asking again
   --    refuse     made to follow "cannot be compiled here:"
   --    file       the name GNAT expects for the unit, which may differ from the one in the crate
   --    generated  <crate>_config.ads, if the crate has one
   --    switches   those for the version of Ada, the encoding and preprocessor symbols; others are dropped
   --    max_bytes  Max_Bytes, for the caller to check where Tree has no sizes
   --    notes      what the person should know, though the crate can be used
   function Plan (Release, Releases, System, Tree, Files, Taken : JSON.Value) return JSON.Value;

   --  A crate with more sources than this is refused as too large for the browser
   Max_Files : constant := 600;
   Max_Bytes : constant := 6_000_000;

end Sources;
