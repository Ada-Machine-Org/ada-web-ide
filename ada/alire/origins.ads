--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

--  Where single files of a crate can be read: GitHub serves them for a commit or a tag, its archives cannot be read
--  by a page.  Releases.Read asks this for the [origin] of a manifest.
package Origins is

   function Locate (Origin : JSON.Value) return JSON.Value;
   --  Origin is the table of the manifest, settled for one system, or null if there is none. The answer is
   --  { host, repo, ref, fixed, dir, raw, tree, web } or, if the page cannot read it, { host, refuse }:
   --    host    in lower case; "" for an address that does not start with http; left out if there is no address, or if
   --            the crate is already compiled
   --    repo    "owner/name"
   --    ref     the commit, tag or branch, also if the manifest names an archive of it
   --    fixed   ref is a commit, so nobody can change what it means
   --    dir     the crate's folder in the repository, without "/" at the end; "" for the top
   --    raw     address of the files, ends in "/"; paths after it count from the top of the repository, not from dir
   --    tree    address of the list of all files, for GitHub's REST API ("git/trees")
   --    web     address for people
   --    refuse  the reason, made to follow "cannot be compiled here:"

end Origins;
