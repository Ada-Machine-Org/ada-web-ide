--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Main package of the module "session" (session.wasm), for shared sessions: several people edit one project at the
--  same time, and their browsers talk to each other directly. src/session/session.js calls it for the project
--  (Merging), src/session/link.js for the connection data (Connections). It offers nothing to Ada code: elaborating
--  it sets Bridge.Handler. No call takes or gives bytes besides its JSON value.
--
--  Calls that need no copy:
--
--    Name         Arguments               Answer
--    essence      description             what the other browser has to know, see Connections.Essence
--    description  essence, offer          SDP text, see Connections.Description
--    shown        name                    the name as others see it
--    fits         any of atoms, name,     null, or as text why this cannot be shared
--                 settings
--    new          me                      number of a new, empty copy of the project
--    open         me, state               number of a new copy with this state
--
--  Calls on a copy, which take its number as "copy" too:
--
--    edit         see Merging.Edit        the change for the others, or null
--    receive      change, from            { applied, waiting, docs, structure, settings, work }
--    undo         redo                    { change, docs, structure, settings, at }, or null
--    allow        who, edit               null
--    state        -                       the state, for "open" in another browser
--    docs         -                       [{ doc, name }...]
--    settings     -                       the settings, or null as long as there are none
--    patch        doc, atoms              [[at, count, [atom...]]...]
--    stamps       doc, at: [index...]     [stamp...]
--    places       doc, at: [stamp...]     [index...]
--    compact      -                       null
--    size         -                       { atoms, bytes, steps }
--    close        -                       null; the number is free again
--
--  Every error is an exception, which reaches JavaScript as an Error with the exception's message, and its full
--  name in capital letters as the name:
--    Merging.Refused         a rule or a limit is broken, there is no such copy, or no room for another one
--    Connections.Not_Usable  connection data that is incomplete or impossible, or a name without visible characters
--    JSON.Format_Error       an argument is of another kind than expected
--    Constraint_Error        an unknown call, no "copy" where one is needed, or a number out of range, such as
--                            a person's ("me", "who")
package Session is
   pragma Elaborate_Body;
end Session;
