--  SPDX-License-Identifier: AGPL-3.0-or-later

with Projects; use Projects;

--  What builds a project outside the IDE: a shell script, and the templates that call it in the CI of Git hosters.
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.
--
--  The script knows how to build; a CI file only installs Alire and calls the script, once for each target and once for
--  GNATprove. A CI file follows the project until a person edits it, which its checksum tells. Called by Delivery.
package Scripts is

   function Build_Script (P : Project) return String;                --  ada-machine.sh
   Ignore : constant String;                                         --  .gitignore

   type Hosters is (GitHub, GitLab, Forgejo, Gitea);
   --  The page names them by these literals in lower case.

   function Name (H : Hosters) return String is
     (case H is when GitHub => "GitHub Actions", when GitLab => "GitLab CI", when Forgejo => "Forgejo", when Gitea => "Gitea");

   function Path (H : Hosters) return String is
     (case H is
         when GitHub  => ".github/workflows/ada-machine.yml",
         when GitLab  => ".gitlab-ci.yml",
         when Forgejo => ".forgejo/workflows/ada-machine.yml",
         when Gitea   => ".gitea/workflows/ada-machine.yml");

   function Template (P : Project; H : Hosters) return String;
   --  The CI file. Its first two lines are a note and a checksum of the others.

   function Is_Edited (File : String) return Boolean;
   --  Did a person write or change this file? Line ends do not count, because Git may change them, nor do blanks and
   --  empty lines at the end of the file.

   procedure Find_Other (File : String; P : Project; Found : out Boolean; Folder : out Text);
   --  A repository has one such file, perhaps for a project in another folder of it. Then Folder is that folder, "" for
   --  the top. Found is False if the file calls the script of P, even if it calls others too, or no script at all;
   --  Folder has no meaning then. If it calls the scripts of several other projects, Folder is that of the first.

private

   Ignore : constant String :=
     "# Written by the Ada Machine IDE: what ada-machine.sh and Alire leave behind" & ASCII.LF
     & "/ada-machine/" & ASCII.LF & "alire/" & ASCII.LF & "/boards/*/bin/" & ASCII.LF & "/boards/*/obj/" & ASCII.LF;

end Scripts;
