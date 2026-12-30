--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  What people type or paste to name a repository or a branch. Both functions answer calls of src/storage/storage.js,
--  see Storage; the messages are shown as they are.
package Storage.Addresses is

   --  { host, repo, rest }, or { error }: a sentence for the person
   --  Accepted are addresses of pages on github.com and gitlab.com, with or without https:// and www., those for git
   --  (https, ssh:// and git@host:owner/name.git), and owner/name alone, which means github.com; an owner with a point
   --  would be taken for a host there. host is in lower case. repo is "owner/name", on GitLab also with subgroups in
   --  between. rest is what follows /tree/: a branch, perhaps with a folder; "" if there is none. Where the branch ends
   --  cannot be told from the address, because its name may contain "/". Escapes such as %20 are left in rest.
   function Repository (Text : String) return JSON.Value;

   --  "" if it can be the name of a branch, else what is wrong. The rules are those of git check-ref-format --branch.
   --  "@" is refused too, because Git reads it as HEAD.
   function Branch_Problem (Name : String) return String;

end Storage.Addresses;
