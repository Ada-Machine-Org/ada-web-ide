--  SPDX-License-Identifier: AGPL-3.0-or-later

--  The build plan: from the packages of a project to an image for a board, and what is to be said about it. JavaScript
--  loads files and runs the tools, in src/compiler/; everything that is decided there is decided here.
--
--  Kits has the boards with their options, Plans the course of a build, Reports what the tools print, Images the
--  formats for flashing. Programs stands between a project and what is compiled of it, Runtimes knows what the
--  runtimes can do. Besides the packages in common, the module contains the lexer of ada/language (see the file
--  "uses"), and Texts has small helpers.
--
--  The calls, with the packages that describe arguments, answers and errors:
--
--  Call        Arguments and bytes            Answer
--  start       see Plans.Start                the first step of a new plan, and its number
--  next        see Plans.Next                 the next step
--  forget      number of the plan             null
--  kits        null                           Kits.All_Kits
--  kit_for     { target, profile }            Kits.Kit_For
--  arguments   { kit, flags, path, more }     Kits.Compiler_Arguments; kit is a description
--  messages    output of the compiler         Reports.Messages
--  frames      null; an ELF file              Images.Stack_Frames
--  files       see Programs.Files             the files for one target
--  places      see Programs.Places            problems of the IDE for messages of the compiler
--  tasking     { texts }; the texts           Programs.Is_Tasking
--  merge       see Programs.Merge             where problems belong in a list
--  doubtful    null                           Programs.Doubtful
--  misfit      see Programs.Misfit            text or null
--  runtimes    see Runtimes.Set_Up            null
--  state, described, compared, beyond, switched, higher, behind, reasons
--              see Runtimes                   the answer of the function of this name; state is State_Of
--  Any other name raises Constraint_Error, "no call ...".
package Build is
   pragma Elaborate_Body;
end Build;
