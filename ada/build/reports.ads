--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;
with Texts;

--  Reads what GNAT, its binder and the linker print. Plans asks it after each tool has run.
--
--  A message is an object:
--     file, line, col    as GNAT says them; columns count characters from 1 on
--     severity           "error" or "warning"
--     msg                in words that suit the IDE, which shows neither line numbers nor the runtime's files
--     rule               what in the runtime it is about: a restriction, a package it does not have, or a file of its
--                        own that is missing (s-taskin). Missing if it is about none of these.
--     by                 the file whose with clause led to a unit that the runtime does not have; else missing. GNAT
--                        reports such a unit where the program starts.
package Reports is

   --  All messages in the output of a tool. Further lines of GNAT for the same place are joined to one message; lines
   --  that are none are left out.
   function Messages (Output : String) return JSON.Value;

   --  What a tool said without a usual place, as messages about the program, whose files are Sources: a package that
   --  needs a body, an internal error of the compiler, or packages that need each other while the program starts. Null
   --  if it is nothing of this.
   function Explanation (Output : String; Sources : Texts.Text_Maps.Map) return JSON.Value;

   --  Why the linker refused a program that cannot work as it is, without a line to blame: { title, text }. Null if it
   --  is something else.
   function Misfit (Output : String) return JSON.Value;

   --  Is one of the messages an error?
   function Has_Error (List : JSON.Value) return Boolean;

end Reports;
