--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Alire crates in the browser: search, versions that fit together, and the units of a crate that get compiled.
--  src/platform/alire.js calls it, and fetches what it asks for.  tools/build-catalogue.mjs uses "read" and "before"
--  to make the list of crates, data/crates.json.
--
--  The module has no access to the network.  Where it lacks a file, it answers what it needs, and the caller asks the
--  same question again with more.  Adding a crate goes like this:
--    1. "open" with data/crates.json, once; "search" works from then on.
--    2. "forget", then "known" for each release of the project's lock.
--    3. "solve"; for each manifest in "need", "read" or "known"; again until there is no "need".
--    4. For each release of the solution "plan"; read the files in "need"; again until there is no "need".
--
--  The calls (package Bridge); "bytes" are those that go along with the arguments:
--
--    Name     Arguments                                  Bytes           Answer
--    toml                                                a TOML file     its tables as an object, see TOML
--    open     data/crates.json                                           null; drops the catalogue there was
--    search   { text, limit: 40 if left out, else > 0 }                see Catalogue.Search
--    read     { name, version }, each may be left out    a manifest      its release, see Releases.Read;
--                                                                        solve knows it from now on
--    known    a release as "read" answered it                            null
--    forget                                                              null; no release is known any more
--    solve    { roots, provided, tools, prefer }                         { need }, { crates } or { why }, see Solver
--    plan     { release, releases, tree, files, taken }                  { need }, { files, generated, switches,
--                                                                        notes, max_bytes } or { refuse }, see Sources.Plan
--    blob                                                any file        its name in git, see Git_Blob
--    matches  { version, set }                                           whether the version is in the set
--    before   { left, right }                                            whether left is the lower version
--    caret    { version }                                                a set, see Versions.Caret
--
--  That versions do not fit or a crate cannot be used is an answer, "why" or "refuse", in words for the person.
--  Exceptions mean that something cannot be read: Constraint_Error with the reason for TOML, manifests, versions, sets,
--  and in "read" also a manifest of another crate or version than asked for; JSON.Format_Error for arguments of the
--  wrong kind.  A call with an unknown name raises Constraint_Error.
--
--  Between calls the module keeps the catalogue and the releases that were read, both in package Catalogue.
package Alire is
   pragma Elaborate_Body;
end Alire;
