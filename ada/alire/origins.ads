--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  Where single files of a crate can be read: GitHub and gitlab.com serve them to a page, also without a token. Their
--  archives cannot be read by a page, and other hosts are refused.  Releases.Read asks this for the [origin] of a
--  manifest.
package Origins is

   --  Origin is the table of the manifest, settled for one system, or null if there is none. The answer is
   --  { host, repo, ref, fixed, dir, raw, tree, web } or, if the page cannot read it, { host, refuse }:
   --    host    in lower case, "gitlab.com" also for www.gitlab.com; "" for an address that does not start with http; left out if there is no address, or if
   --            the crate is already compiled
   --    repo    "owner/name"; on gitlab.com there may be more groups: "group/group/name"
   --    ref     the commit, tag or branch, also if the manifest names an archive of it
   --    fixed   ref is a commit, so nobody can change what it means
   --    dir     the crate's folder in the repository, without "/" at the end; "" for the top
   --    raw     address of the files, ends in "/". On GitHub a path follows, which counts from the top of the repository,
   --            not from dir; on gitlab.com the file's name in git and "/raw"
   --    tree    address of the list of all files: "git/trees" of GitHub's REST API, or "repository/tree" of GitLab's,
   --            which gives 100 of them and more with "&page=2" and so on
   --    web     address for people
   --    refuse  the reason, made to follow "cannot be compiled here:"
   function Locate (Origin : JSON.Value) return JSON.Value;

end Origins;
