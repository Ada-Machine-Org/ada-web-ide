--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Where a project is kept, as far as it can be decided without touching a folder or a Git host:
--  which files belong to it, what has to be written, and how two versions become one. The calls are listed in the body.
with Bridge;
with JSON;

package Storage is

   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

end Storage;
