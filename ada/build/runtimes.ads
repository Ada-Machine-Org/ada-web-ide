--  SPDX-License-Identifier: AGPL-3.0-or-later
with JSON;

--  What the IDE knows about the runtimes: which one a target has, how two compare, and which packages of a project need
--  what. For src/platform/runtimes.js, which has the words for it.
--
--  A statement is one thing a runtime can do, such as "tasks" or "heap". The facts, read from the runtimes in
--  compiler/, say for each kit which of them hold. A profile is what a project chooses: light, light-tasking or
--  embedded, each a superset of the one before.
package Runtimes is

   --  To be called before the others, and again when something of it changes. Args: profiles, their names from the
   --  lowest to the highest; targets, [{ id, max }] with the highest profile of each; statements, their names in the
   --  order they are shown; facts, { kit: facts } from data/runtimes.json.
   procedure Set_Up (Args : JSON.Value);

   --  Args: target, profile. The answer: state, "built" if the browser can compile for it, "simulated" if not, "none"
   --  if the target cannot have this runtime; kit, or null.
   function State_Of (Args : JSON.Value) return JSON.Value;

   --  Args: targets, profile. The targets with facts about this runtime: of the given ones, or else (other is then
   --  true) the first one that the IDE has it for. The answer: list, [target]; other.
   function Described (Args : JSON.Value) return JSON.Value;

   --  What switching between two runtimes means on each target that has facts about both. Args: targets, from, to.
   --  The answer: [{ target, gains, loses, packs: { gains, loses }, from, to }]: statements, packages, and the kits of
   --  the two.
   function Compared (Args : JSON.Value) return JSON.Value;

   --  Problems of the analysis come as [document, code, about]; of those with the code "runtime", about is the
   --  statement that says why. A finding is [package, [statement]], for packages for which a runtime is not enough.

   --  Args: [problem]. The answer: [finding]
   function Beyond (Problems : JSON.Value) return JSON.Value;

   --  What switching means for the packages of a project, in two steps. Args: from, to; in the second step also found,
   --  the problems for each profile that was asked for, in the same order, and current, those of the project as it is.
   --  The first answer: analyse, [profile]. The second one:
   --     needed   [finding]: only this runtime and higher ones are enough for them
   --     lost     [finding]: enough now, but no longer
   --     lacking  [finding]: not enough before and after
   --     instead  a lower runtime that is enough where the current one is not, or null
   --     unread   packages with syntax errors, about which nothing is known
   function Switched (Args : JSON.Value) return JSON.Value;

   --  The first profile above this one that has what the statement says on one of these targets, or null.
   --  Args: targets, profile, statement.
   function Higher (Args : JSON.Value) return JSON.Value;

   --  The place in the descriptions that explains a problem, { runtime, id }, or null if no limit of the runtime is
   --  behind it. Args: profile of the project; code, about, rule and targets of the problem. id is a statement,
   --  "packages" or "restrictions".
   function Behind (Args : JSON.Value) return JSON.Value;

   --  What is behind a "no", for people: without the names of the runtime's own files. Args: why, what the compiler
   --  gave as reasons; restrictions, those in force. The answer: restrictions, missing.
   function Reasons (Args : JSON.Value) return JSON.Value;

end Runtimes;
