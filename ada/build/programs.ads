--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge;
with JSON;

--  Between a project of the IDE and what is compiled of it for one target: which files the compiler gets, where its
--  messages belong in the project, and whether the result can work on the board. For src/platform/program.js.
--
--  A place in the source is a token: the view lays the source out anew for every width, the tokens stay. Texts come as
--  texts, [[file, bytes]], with the texts themselves as the bytes of the call.
package Programs is

   --  The name of the package that a document belongs to: "climate" for "climate@pico#body".
   --  Constraint_Error if this is no document.
   function Name_Of_Document (Id : String) return String;

   --  Args: name of the project; target; docs, its documents, such as "board@pico#body"; wanted, its crates; here, the
   --  crates whose sources are there; known, those that need none.
   --  The answer: files, [[document, file]] for this target in the order of docs; main, the file of the unit that
   --  starts, without ending, or null; absent, the wanted crates that are neither here nor known.
   --  Constraint_Error if a document has no such name.
   function Files (Args : JSON.Value) return JSON.Value;

   --  Args: messages, as Plans has them; target; main, as above; absent, as above; texts; crates, [{ name, requires,
   --  specs }] with the names of the crates each needs and of the files with its specs.
   --  The answer has a problem of the IDE for each message, or null for a warning about something outside the project:
   --     severity, msg, rule   as in the message; msg may say more
   --     code                  "compiler", or "crate-source" for errors in crates, with the name in crate
   --     targets               the target
   --     file, tok             where it is shown: for a crate the first with clause that needs it, for other files
   --                           outside the project the beginning of the main unit
   function Places (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

   --  Does the program need a runtime with tasks? Looks at the words, so that it is known before anything is compiled.
   function Is_Tasking (Args : JSON.Value; Data : Bridge.Bytes) return Boolean;

   --  The same finding for several targets is one problem. Args: list, the problems so far; more, those to add. Of a
   --  problem only doc, tok, msg, severity and targets count. The answer has [index, [target]] for each of more: the
   --  place in the list from 0 on, or -1 if it is to be added at the end, and the targets which that problem lacks.
   function Merge (Args : JSON.Value) return JSON.Value;

   --  Codes of errors of the analysis that do not keep the compiler from having the last word. The others mean that
   --  there is no program yet, or not for this target.
   function Doubtful return JSON.Value;

   --  Why an image cannot work on the board although it was linked, or null. Args: made, with flash, ram, stack, tasks
   --  and frames as in the end of a plan; target, { short, flash, ram }: its name and its bytes.
   function Misfit (Args : JSON.Value) return JSON.Value;

end Programs;
