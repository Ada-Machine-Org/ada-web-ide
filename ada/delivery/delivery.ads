--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Derives from a project what other tools need: Alire crates, project files, a build script and CI templates.
--  This is the main package of the module "delivery"; its body installs the handler of the calls. They come from
--  src/platform/delivery.js; src/ui/share.js calls "lock" too, for the project of a shared session:
--
--    Name     Arguments            Answer
--    derive   project              { files: { path: text },       everything to store next to the sources
--                                    edited: [ path ],            CI files that a person changed
--                                    other: { path: folder },     CI files that build a project in another folder
--                                    crate }                      name of the shared crate
--    ci       { project, hoster }  { path, text }                 a new CI file for this hoster
--    hosters  null                 [ { id, name, path } ]         all hosters, and where each expects its file
--    lock     text                 [ release ]                    what is usable in an ada-machine.lock, see Locks
--    zip      { folder, files }    null, and the bytes of the archive
--
--  For the members of project see Projects.Project. Paths count from the folder of the project, those of CI files from
--  the top of the repository.
--  derive returns only CI files that the project has already. One that a person changed, or that builds a project in
--  another folder, comes back as it is; the others are written anew.
--  Nothing is kept from one call to the next; src/core/ada.js relies on that after a breakdown.
--  Errors: Constraint_Error for an unknown call, hoster or target, JSON.Format_Error for a value of another kind than
--  expected.
package Delivery is
   pragma Elaborate_Body;
end Delivery;
