--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  A release of a crate, read from its manifest in an index. What depends on the system is settled here.
--  Names and e-mail addresses of authors and maintainers are left out: nothing here needs them.
--  Releases go to JavaScript and come back: the page keeps them in the browser, and the project's lock is made of them.
--  The format of manifests is described in Alire's documentation, "Catalog format specification".
package Releases is

   --  The manifest cannot be used: no name, a version or set that cannot be read, or a case on an unknown property
   --  or without branches
   Error : exception;

   --  The system Alire would report: { property: value }, with the properties a manifest may have a case for.
   --  The firmware runs elsewhere, but manifests only know development computers.
   function Default_System return JSON.Value;

   --  Manifest is what TOML.Parse made of the file. The answer is
   --  { name, version, description, licenses, website, depends: [{ name, set }], forbids: [{ name, set }],
   --    provides: [{ name, version }], available, system, origin, externals: { NAME: value }, projects: [path],
   --    config: { disabled, ada, gpr, dir, variables: { NAME: {...} }, values: { crate: { NAME: value } } }, action,
   --    ada_version: [switch] }:
   --    name         in lower case, also in depends, forbids and provides
   --    version      with all three numbers; "" if the manifest has none, as for crates of an operating system
   --    licenses     a string; the items of a list have ", " between them
   --    available    whether the manifest says so for this system; True if it says nothing
   --    system       it has no sources but stands for something the operating system provides
   --    origin       see Origins
   --    externals    what the crate sets for external ("NAME") in the project files of all crates
   --    projects     project files, relative to the crate's folder; <name>.gpr if the manifest names none
   --    config       disabled: there are no generated files; ada, gpr: which of them there are; dir: their folder;
   --                 variables: the crate's settings as in the manifest, with type, default, first, last and values;
   --                 values: what the crate sets for others and for itself
   --    action       "post-fetch" or "pre-build" if the crate has such an action, which may change its sources; else ""
   --    ada_version  switches such as "-gnat2022"
   function Read (Manifest, System : JSON.Value) return JSON.Value;

   --  Settles every "case(os)" and the like in V: its branch for System takes its place, or the branch "..." if none
   --  fits. V itself is not changed.
   function Settled (V, System : JSON.Value) return JSON.Value;

end Releases;
