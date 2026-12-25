--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Finds the newest versions of crates that fit together, or says why there are none.

with JSON;

package Solver is

   --  Roots: [{ name, set }], what the project itself needs.
   --  Options: { provided: { crate: version }  what is there already and cannot change, such as the compiler,
   --    tools: [crate]  programs a build does not need; every version will do,
   --    prefer: { crate: version }  tried first, so that a plan stays as it is where possible }.
   --  Answers { need: [{ name, version, url }] }  manifests to read before asking again,
   --  { crates: [release] }  what others depend on comes first,  or  { why: reason }.
   function Solve (Roots, Options : JSON.Value) return JSON.Value;

end Solver;
