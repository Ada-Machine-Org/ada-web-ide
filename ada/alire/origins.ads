--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Where single files of a crate can be read: GitHub serves them for a commit or a tag, its archives cannot be read
--  by a page.

with JSON;

package Origins is

   --  { host, repo, ref, fixed, dir, raw, tree, web } or, if the page cannot read it, { host, refuse }.
   --  fixed: ref is a commit, so nobody can change what it means. raw ends in "/"; tree lists the files.
   function Locate (Origin : JSON.Value) return JSON.Value;

end Origins;
