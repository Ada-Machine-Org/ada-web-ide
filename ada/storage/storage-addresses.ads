--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What people type or paste to name a repository or a branch
with JSON;

package Storage.Addresses is

   --  { host, repo, rest }, or { error }. rest is what follows /tree/: a branch, perhaps with a folder.
   function Repository (Text : String) return JSON.Value;

   --  "" if Git accepts it as the name of a branch, else what is wrong
   function Branch_Problem (Name : String) return String;

end Storage.Addresses;
