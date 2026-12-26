--  SPDX-License-Identifier: AGPL-3.0-or-later
--  A release of a crate, read from its manifest in an index. What depends on the system is settled here.
--  Names and e-mail addresses of authors and maintainers are left out: nothing here needs them.

with JSON;

package Releases is

   Error : exception;

   --  The system Alire would report. The firmware runs elsewhere, but manifests only know development computers.
   function Default_System return JSON.Value;

   --  { name, version, description, licenses, website, depends: [{ name, set }], forbids: [{ name, set }],
   --    provides: [{ name, version }], available, system, origin (see Origins), externals: { NAME: value },
   --    projects: [path],
   --    config: { disabled, ada, gpr, dir, variables: { NAME: {...} }, values: { crate: { NAME: value } } }, action,
   --    ada_version: [switch] }
   function Read (Manifest, System : JSON.Value) return JSON.Value;

   --  Settles every "case(os)" and the like in V: its branch for System takes its place
   function Settled (V, System : JSON.Value) return JSON.Value;

end Releases;
