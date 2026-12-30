--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
with JSON;

--  From Ada sources to an image for a board: which tool runs when, on which files and with which options. A plan only
--  says what to do. src/compiler/driver.js runs the tools and tells how it went, in any order: units are compiled
--  side by side, and each one that is done names those to compile next.
--
--  The course: compile everything the main procedure needs and every unit of the project, so that those it does not
--  use are checked too; bind; compile the binder's file; link what is used; make the image. If units have errors, the
--  others are still compiled, to report all errors at once, and then the plan ends.
--
--  Step, the answer to Start and Next:
--     say     [[text, compiled, known]]: progress; compiled and known count units and are missing after compiling
--     phase   "bind" or "link" when this begins, else missing
--     run     jobs to start now, in this order. Empty while others are still running.
--     end     missing until all is done, see below
--  Job:
--     id       its number in the plan
--     tool     gnat1, gnatbind or ld.lld
--     args     its arguments
--     sources  whether it reads the files of the project (/app/...) and of the crates (/crates/...)
--     files    paths of files that earlier jobs made and it reads
--     outputs  paths of the files it makes
--     read     path of the output that Next wants to see; missing if none
--     key      only for units of libraries and crates, which do not change: the result may be kept under this name for
--              other builds with the same kit, and be passed to Next instead of running the job
--     source   only for units of crates: path of the source, which Next wants to see if the job fails
--  End has one of these members:
--     errors   messages (see Reports) of a program with errors, all there are
--     misfit   { title, text }: the program cannot work as it is, but no line is to blame
--     failed   id of the job that failed for a reason that is not the program's
--     wrong    text: the image is of no use
--     made     { problems, stack, tasks, units } and the members of Images.Make: the warnings; the bytes of stack for
--              the main program, or null if it has what is left of the RAM; whether the kernel for tasks is in it; and
--              how many units are linked. The bytes of the answer are those of Images.Make.
--  In messages of a plan, crate names the crate that is at fault, for units of crates.
package Plans is

   --  Args: kit; main, the unit that starts, as a file name without ending; texts, [[file, bytes]] of the project,
   --  whose texts are the bytes of the call; lib and rts, the names of the files in these folders of the kit's library;
   --  crates, [{ name, id, files: [name], switches: [option] }].
   --  The answer is a step that has also plan, the number for Next.
   --  Constraint_Error for an unknown kit.
   function Start (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

   --  Args: plan; job; code, the exit code; out, what it printed; trapped, whether it broke down instead of ending.
   --  Data: the file that the job wants read if the code is 0, else that of its source.
   --  Constraint_Error if there is no such plan or job.
   function Next (Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value;

   --  Gives the memory of a plan back, whether it has ended or not. Harmless if there is none. Numbers are not used
   --  again, so that a tool that is still running cannot disturb a later plan.
   procedure Forget (Number : Integer);

end Plans;
