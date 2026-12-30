--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  Which files a project consists of. Beside its alire.toml:
--     src/<unit>.ads, .adb               the packages and the start procedure
--     boards/<target>/board.ads, .adb    one variant of package Board per target
--  An existing crate may have its Board in src/ if it is clear for which target it is, and its sources at the top
--  instead of in src/. Paths that were read are kept, but such a Board moves to boards/ once there are several targets.
--
--  Documents have the names of src/platform/project.js: "climate.alarm#spec", "board@pico#body". Paths count from the
--  top of the folder or repository, use "/" and never begin with it. The root of a project is the folder with its
--  alire.toml, "" for the top.
--
--  The functions answer the calls of the same names, see Storage. The texts of files are UTF-8.
package Storage.Layout is

   --  { paths } -> [ { root, program } ]
   --  One entry for each alire.toml that is not that of a board's crate; those with a start procedure come first.
   --  Without any, the top counts as a project if it or its src/ holds Ada files. An empty array: no project here.
   function Projects (Args : JSON.Value) return JSON.Value;

   --  { paths, root } -> the paths that have to be read before Read is called
   function Wanted (Args : JSON.Value) return JSON.Value;

   --  { paths, root, files, name, unreadable, boards, profiles, ignore } ->
   --  { name, docs, paths, sources, settings : { targets, runtime, crates }, known, notes, unreadable }
   --
   --  Arguments:
   --     files       { path : text }, what was read of the Wanted ones
   --     unreadable  [ path ]: files that are not UTF-8
   --     name        the project's name if there is no manifest that tells it; it may be any text
   --     boards      [ { id, hal } ]: all targets that the IDE knows, at least one. The first is the last resort.
   --     profiles    the ids of the runtimes
   --     ignore      dependencies that follow from targets and runtime, and so are not crates that somebody added
   --  Answer:
   --     docs, paths { document : text } and { document : path }
   --     sources     the folder of the sources below root: "src", or "" if they stand beside the manifest
   --     known       False if targets were guessed
   --     notes       sentences for the person: what was guessed or not opened, and why
   --     unreadable  { document : path }. The document of an unreadable manifest is "".
   function Read (Args : JSON.Value) return JSON.Value;

   --  { root, sources, paths, now, base, raw, stored, exists, derived, was, settings, before, needs, needed, same } ->
   --  { files : [ { path, action, text, doc } ], paths }, or { problem } if nothing may be written
   --
   --  Arguments:
   --     root, sources, paths  as Read returned them; "src" and {} for a project that is not stored yet
   --     now, base        { document : text }: as it shall be, and as it was read; base is {} if it is not stored yet.
   --                      Both laid out alike, so that white space alone is no change.
   --     raw              { document : text }: the base as it stands in the files
   --     exists           all paths that are taken
   --     derived, was     the derived files (see ada/delivery) for the settings now and before: { path : text } or
   --                      { path : { text, always } }. Their paths count from root, those with a leading "/" from the
   --                      top of the repository. was is {} or null for a project that is not stored yet.
   --     stored           { path : text }: those derived files that are there; {} for a project that is not stored yet
   --     settings, before { targets, runtime, crates } now and before. They are compared with JSON.Same, so the
   --                      members and elements have to come in the same order.
   --     needs, needed    the dependencies that the shared manifest has to have now, and before
   --     same             { path : text }: what some of the files hold that were in the way of an earlier attempt.
   --                      One that holds what would be written is not in the way.
   --  Answer:
   --     files            action is "create", "update" or "delete"; the last one has no text. doc is missing for
   --                      derived files. A file without a change is not in the list.
   --     paths            as the argument, brought up to date
   --     problem          the paths of files in the way: no new file replaces one that is there
   function Plan (Args : JSON.Value) return JSON.Value;

end Storage.Layout;
