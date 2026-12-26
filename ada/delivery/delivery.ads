--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Derives from a project what other tools need: Alire crates, project files, a build script and CI templates.
--  Called through src/platform/delivery.js:
--    derive  project            -> { files: { path: text }, edited: [paths of CI files that a person changed] }
--    ci      { project, hoster } -> { path, text }
--    hosters null               -> [{ id, name, path }]
--    zip     { folder, files }  -> null, and the bytes of the archive
package Delivery is
   pragma Elaborate_Body;
end Delivery;
