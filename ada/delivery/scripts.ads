--  SPDX-License-Identifier: AGPL-3.0-or-later
--  What builds a project outside the IDE: a shell script, and the templates that call it in the CI of Git hosters.
--  What is written here goes into users' projects and is Apache-2.0 WITH LLVM-exception there, see LICENSING.md.

with Projects; use Projects;

package Scripts is

   function Build_Script (P : Project) return String;                --  ada-machine.sh
   Ignore : constant String;                                         --  .gitignore

   type Hosters is (GitHub, GitLab, Forgejo, Gitea);
   function Name (H : Hosters) return String is
     (case H is when GitHub => "GitHub Actions", when GitLab => "GitLab CI", when Forgejo => "Forgejo", when Gitea => "Gitea");
   function Path (H : Hosters) return String is
     (case H is
         when GitHub  => ".github/workflows/ada-machine.yml",
         when GitLab  => ".gitlab-ci.yml",
         when Forgejo => ".forgejo/workflows/ada-machine.yml",
         when Gitea   => ".gitea/workflows/ada-machine.yml");

   --  Its first lines hold a checksum of the others
   function Template (P : Project; H : Hosters) return String;
   --  Did a person write or change this file? Line ends do not count, because Git may change them.
   function Is_Edited (File : String) return Boolean;
   --  A repository has one such file, perhaps for a project in another folder of it. Then Folder is that folder, "" for the top.
   procedure Find_Other (File : String; P : Project; Found : out Boolean; Folder : out Text);

private

   Ignore : constant String :=
     "# Written by the Ada Machine IDE: what ada-machine.sh and Alire leave behind" & ASCII.LF
     & "/ada-machine/" & ASCII.LF & "alire/" & ASCII.LF & "/boards/*/bin/" & ASCII.LF & "/boards/*/obj/" & ASCII.LF;

end Scripts;
