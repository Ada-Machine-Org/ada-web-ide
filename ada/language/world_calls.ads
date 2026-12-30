--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

with Worlds;

--  The calls from the page about texts and worlds. src/ada/model.js makes them (slotOf and class World); Language
--  passes them on. This package keeps the worlds, Units the texts; Worlds does the work.
--
--  A text has a slot, a world a number, both from 1 on. They are kept until the page drops them, which it does when
--  nothing there refers to them any more. Slots and numbers are used again afterwards.
--
--  Arguments are a JSON array. An answer has a JSON value and 32-bit integers in a row (see Output):
--
--    Name     Arguments                       JSON value        Integers
--    unit     is body, has origin; the        slot              -
--             text as bytes in UTF-8
--    text     the same                        [slot, problems]  the same as of the call "declare" of Language
--    world    slot, ...                       number            [slot] of specs, [slot] of bodies, then up to the
--                                                               end the Links: ref of the declaration, ref of the
--                                                               completion, Is_Both as 1 or 0
--    pairs    world                           null              the same as of "world"
--    drop     [slot, ...], [number, ...],     null              -
--             [analysis, ...]
--    resolve  world, slot, [name, ...]        [problem, ...]    [token, ref]; known tokens, then -1; for each
--                                                               problem: owner, [ref], and with code 5 low, high
--    name     world, slot, token, scope or    null              ref and last token of the name;
--             -1, is plain                                      [token, [ref], ref, ref it is selected from];
--                                                               [open, close, ref]
--    visible  world, slot, token              null              [ref]
--    members  world, slot, symbol             null              [ref]
--    follow   world, slot, symbol             null              ref
--    type     world, slot, symbol             null              ref
--    lookup   world, slot, scope, name        null              [ref]
--    withed   world, slot                     [name, ...]       -
--    keys     world, 0, [slot, ...]           [[key, name],     ref of each
--                                             ...]
--    declared world, 0, [slot, ...],          [declaration,     -
--             [[slot, file, bytes], ...];     ...]
--             their texts as bytes
--
--  From resolve on, a list [slot, token] of Worlds.Unsure comes last.
--  [x] among the integers is a list: how many, then each. ref is a Worlds.Ref: slot and symbol, or 0 and the
--  negative number of Nothing or of one of the opaque ones. low and high are a Long_Float each, as two integers.
--  Tokens, scopes and symbols count from 0.
--
--  world: the order of the slots matters where names are the same, see Worlds.Pair.
--  drop: the last ones are analyses of Project_Calls. Their worlds have to be dropped as well.
--  resolve: the names are Absent_Units, in lower case; with null they stay as they are. A problem is [from, token,
--  code, message, unit name] with the position of the code in Worlds.Codes.
--  name: with scope -1 the name is looked up from where it stands. is plain: see Worlds.Read_Parts.
--  keys, declared: see Subprogram_Keys; the slots are those of the project's own units.
--  lookup: the name in lower case. withed: names in lower case.
--
--  Errors: Constraint_Error for a slot or number that is not in use, or if there are too many texts at once;
--  JSON.Format_Error for arguments that are missing or of a wrong kind; Assertion_Error (Ada.Assertions) for a text
--  of more than Tokens.Max_Length bytes. Texts with syntax errors are no error. Tokens, scopes and symbols must
--  exist: whether they do is not checked, and Constraint_Error is likely but not certain if they do not.
package World_Calls is

   --  Is Name one of the calls above?
   function Is_Call (Name : String) return Boolean;

   --  Does the call. Text is the text of "unit" or the texts of "declared", and unused otherwise. The integers are
   --  left in Output.Numbers, which the caller sends. A name that is no call must not be given: see Is_Call.
   function Handle (Name : String; Args : JSON.Value; Text : String) return JSON.Value;

   --  Gives a world a number, under which the page can ask it and has to drop it.
   function Keep (W : Worlds.World_Access) return Positive;

end World_Calls;
