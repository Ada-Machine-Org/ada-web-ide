--  SPDX-License-Identifier: AGPL-3.0-or-later

with JSON;

--  The calls from the page about projects: what is wrong with them, and refactorings. src/platform/project.js,
--  src/platform/targets.js, src/ada/refactor.js and src/ada/model.js make them; Language passes them on. This package
--  reads arguments and writes answers, and keeps the analyses; Projects, Plans and Refactorings do the work.
--
--  No text of a project goes back and forth: the page sends a text once, with the call "text" or "unit" of World_Calls,
--  and names its slot from then on. Only the texts that a refactoring has changed come back.
--
--  An analysis has a number from 1 on. It is kept until the page drops it (call "drop" of World_Calls). Its worlds have
--  numbers as those of the call "world" and are dropped like them.
--
--  Arguments are a JSON array. An answer has a JSON value and 32-bit integers in a row (see Output):
--
--    Name         Arguments                      JSON value          Integers
--    platform     { profiles, targets, index }   null                -
--    limit        target, ...                    [rank, target]      -
--    effective    target, profile                profile             -
--    preset       [target, ...], profile         [crate, ...]        -
--    library      crate, ...                     null                -
--    clashes      name, [doc, ...], [[crate,     [[doc, crate,       -
--                 [file, ...]], ...]             fixed], ...]
--    main_names   name                           [name, ...]         -
--    foreign      name                           reason or ""        -
--    analyse      project, full                  analysis            -
--    refs         analysis, world, doc           null                [token, ref]; known tokens
--    symbols      analysis, doc, position        null                [ref]
--    occurrences  analysis, [slot, symbol], ...  null                [ref], [doc, token, flags]
--    movable      analysis, [slot, symbol], ...  boolean             -
--    fixes        analysis, doc, problem         [title, ...]        -
--    plan         project, kind, doc, ...        plan                -
--    token        position; the text as bytes    token or -1         -
--    signatures   slot                           [string, ...]       -
--    comment      slot, symbol                   string              -
--    where        slot, position                 string              -
--    number       literal                        number or null      -
--
--  Documents, worlds and problems are numbers from 0 on, in the order in which they were sent or came back; crates in
--  "library" and "clashes" as well. Targets and profiles go by their ids, documents by their number except where they
--  are new. ref and [x] among the integers are as in World_Calls, positions UTF-16 units. A slot and a symbol name a
--  declaration.
--
--  platform: the data of src/platform/targets.js, see Targets.Set. Has to be the first call of all these.
--  limit: the highest profile that all targets can run, and the one that sets the limit, or null
--  library: crates, each [name, is from an index, [[file, slot], ...], [file, ...]]: its specs, and all its files.
--  It replaces what was there and holds for all later calls. The slots have to stay in use until the next one.
--  main_names: what the project's procedure may be called.
--  project: [name, [target, ...], profile, [crate, ...], [crate of the library, ...], [[doc, slot], ...]], where the
--  fifth are the crates of the library that the project's plan names.
--  full: see Projects.Analyse. analysis: { id, targets: [target, ...], worlds: [[number, [crate of the library, ...]],
--  ...], problems: [[doc, [problem, ...]], ...], stumbled: [doc, ...] }. A problem has severity, from, to, msg, code,
--  targets; everywhere if these are all targets; and, where they are known, tok, name, about, crate, and owner and sym
--  as [slot, symbol].
--  refs: with the known tokens up to the end. The document must be one that the world sees.
--  occurrences: flags 1 for a declaration, 2 where it is written to; the first list is the group, see References
--  fixes: see Quick_Fixes. There may be none.
--  plan: { error } with the reason, and overloads if it is known, or { title, summary, where, name, count, packages, inComments, others,
--  overloads, focus, renamed, docs }, some of them only where they apply, see Plans.Plan. focus: { doc, find, pos }. renamed: [old id,
--  new id], ... of documents. docs: [id, number of the document whose text it has kept, or null, text or null], ... in
--  the order of the new project.
--  Kinds of plans, and what follows the document:
--    rename       position, new name, also in comments, also all overloads
--    procedure    from, to, new name
--    constant     from, to, new name, all
--    named        position
--    withs        analysis
--    body         -
--    move         position, name of the package
--    fix          analysis, its number of the document, problem, offer: numbers as in "fixes"
--  signatures: of all symbols of a text, each on one line, see Fragments.Signature
--  comment: the comments of a declaration, as prose. where: like Climate.Measure, or "" without a unit
--  number: the value of an integer literal
--
--  Errors: as in World_Calls. Texts and projects that are wrong are no error.
package Project_Calls is

   --  Is Name one of the calls above?
   function Is_Call (Name : String) return Boolean;

   --  Does the call. Text is the text of "token" and unused otherwise. The integers are left in Output.Numbers, which
   --  the caller sends.
   function Handle (Name : String; Args : JSON.Value; Text : String) return JSON.Value;

   --  Forgets an analysis, not its worlds.
   procedure Drop (Number : Positive);

end Project_Calls;
