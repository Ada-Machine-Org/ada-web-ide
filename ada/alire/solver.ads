--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  Finds the newest versions of crates that fit together, or says why there are none.
--  Alire calls it for "solve". It takes crates and releases from Catalogue, which has to be open.
package Solver is

   --  Roots: [{ name, set }], what the project itself needs.
   --  Options: { provided: { crate: version }  what is there already and cannot change, such as the compiler,
   --    tools: [crate]  programs a build does not need; every version will do, and none is in the answer,
   --    prefer: { crate: version }  tried first, so that a plan stays as it is where possible }.
   --  Answers { need: [{ name, version, url }] }  manifests to read before asking again,
   --  { crates: [release] }  what others depend on comes first,  or  { why: reason }, a sentence.
   --  Provided crates are not in the answer. The reason is about the first dead end, that of the versions tried first;
   --  it is also part of the answer when the search takes too long.
   --  Raises Versions.Error when it meets a set or a version that cannot be read.
   function Solve (Roots, Options : JSON.Value) return JSON.Value;

end Solver;
