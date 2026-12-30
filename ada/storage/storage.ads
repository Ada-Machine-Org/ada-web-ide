--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  Where a project is kept, as far as it can be decided without touching a folder or a Git host: which files belong
--  to it, what has to be written, and how two versions become one. This is the main package of the module "storage".
--
--  Its only caller is src/storage/storage.js, which leaves reading and writing to a "place": src/storage/folder.js
--  (a folder of this computer) or src/storage/hosts.js (GitHub, GitLab). Nothing is kept between calls: every call
--  gets the lists of paths and the texts that it needs. Opening a project is "wanted", then "read"; storing one is
--  "plan"; if the stored version has changed in the meantime, "merge" comes first.
--
--  Calls, with the package that answers them:
--
--     Name      Arguments                     Answer                                  See
--     address   { text }                      { host, repo, rest } or { error }       Storage.Addresses
--     branch    { name }                      "" or what is wrong with it             Storage.Addresses
--     projects  { paths }                     [ { root, program } ]                   Storage.Layout
--     wanted    { paths, root }               [ path ]                                Storage.Layout
--     read      { paths, root, files, ... }   { name, docs, paths, settings, ... }    Storage.Layout
--     plan      { root, now, base, ... }      { files, paths } or { problem }         Storage.Layout
--     merge     { docs, settings, choices }   { docs, settings, conflicts, theirs }   below
--
--  merge joins two versions of a project that come from the same base:
--
--     docs      [ { id, base, ours, theirs } ]: texts, null where there is no such document. The caller lays them out
--               alike beforehand, so that white space makes no difference. The answer has { id : text }, without the
--               documents that are gone.
--     settings  { base, ours, theirs }, each { targets, runtime, crates, ci, lock }; base may be null. The answer has
--               one of these.
--     choices   { key : "ours" | "theirs" }, or null
--     conflicts [ { key, id, name, ours, theirs } ]: those without a choice. For them the merged text holds ours.
--               The key is "<id>/<number>" for a place in a document, the id for a document that one side removed or
--               both added, "runtime" for the runtime. Numbers count the conflicts of one document, so a key is valid
--               only for the same three texts: to decide, repeat the call with choices added.
--     theirs    [ id ]: the documents that the other side changed
--
--  What a person has to know is part of an answer (error, notes, problem, conflicts). Exceptions mean a mistake of the
--  caller: JSON.Format_Error if a value has another kind than expected, Constraint_Error for an unknown call.
package Storage is

   --  Answers one call. Data is not used by any of them. The package body makes this function the Bridge.Handler.
   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

end Storage;
