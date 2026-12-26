--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Which files a project consists of. Beside its alire.toml:
--     src/<unit>.ads, .adb               the packages and the start procedure
--     boards/<target>/board.ads, .adb    one variant of package Board per target
--  An existing crate may have its Board in src/ if it depends on the HAL of one target. Paths that were read are kept.
--  Documents have the names of src/platform/project.js: "climate.alarm#spec", "board@pico#body".
with JSON;

package Storage.Layout is

   --  { paths } -> [ { root, program } ], programs first
   function Projects (Args : JSON.Value) return JSON.Value;

   --  { paths, root } -> the paths that have to be read
   function Wanted (Args : JSON.Value) return JSON.Value;

   --  { paths, root, files, name, unreadable, boards : [ { id, hal } ], profiles, ignore } ->
   --  { name, docs, paths, sources, settings : { targets, runtime, crates }, known, notes, unreadable : { doc : path } }
   --  known is False if targets were guessed. The document of an unreadable manifest is "".
   function Read (Args : JSON.Value) return JSON.Value;

   --  { root, sources, paths, now, base, raw, stored, exists, derived, was, settings, before, needs, needed, same } ->
   --  { files : [ { path, action, text, doc } ], paths }, or { problem }
   --  problem lists the files in the way. same : { path : text } are some of them; one that holds what would be written is not in the way.
   function Plan (Args : JSON.Value) return JSON.Value;

end Storage.Layout;
