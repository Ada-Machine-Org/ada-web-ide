--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Texts; use Texts;

package body Origins is

   use type JSON.Kinds;

   --  The full name of a commit in git
   function Is_Commit (S : String) return Boolean is (S'Length = 40
     and then (for all C of S => C in '0' .. '9' | 'a' .. 'f'));

   --  These parts become an address, so nothing else may be in them
   function Is_Plain (S : String) return Boolean is
     (S /= "" and then S not in "." | ".." and then not Contains (S, "..")
      and then (for all C of S => C in '0' .. '9' | 'a' .. 'z' | 'A' .. 'Z' | '.' | '-' | '_' | '+' | '/'));

   GitLab_API : constant String := "https://gitlab.com/api/v4/projects/";

   function Without (S, Suffix : String) return String is (if Ends (S, Suffix) then
     S (S'First .. S'Last - Suffix'Length) else S);
   function Without_Start (S, Prefix : String) return String is
     (if Starts (S, Prefix) then S (S'First + Prefix'Length .. S'Last) else S);

   function Locate (Origin : JSON.Value) return JSON.Value is
      R : constant JSON.Value := JSON.New_Object;

      function Refuse (Why : String) return JSON.Value is
      begin
         R.Set ("refuse", Why);
         return R;
      end Refuse;

   begin
      if Origin.Kind /= JSON.Object_Kind then
         return Refuse ("it has no sources of its own");
      elsif Origin.Get ("binary").Kind = JSON.Boolean_Kind and then Origin.Bool ("binary") then
         return Refuse ("it is a program or library that is already compiled for a computer");
      elsif Origin.Get ("url").Kind /= JSON.String_Kind then
         return Refuse ("it has no sources for this system");
      end if;
      declare
         URL     : constant String := Origin.Str ("url");
         Plain   : constant String := Without_Start (URL, "git+");
         Address : constant String := Without_Start (Without_Start (Plain, "https://"), "http://");
         Parts   : constant Lists.Vector := Split (Address, '/');
         Host    : constant String := (if Parts.Is_Empty then "" else Lower (Parts.First_Element));

         function Rest (From : Positive) return String is
            L : Lists.Vector;
         begin
            for I in From .. Parts.Last_Index loop
               L.Append (Parts (I));
            end loop;
            return Join (L, "/");
         end Rest;

         On_GitLab : constant Boolean := Host in "gitlab.com" | "www.gitlab.com";

         --  GitLab has groups in groups, so its repository is all that comes ahead of "/-/", which begins what belongs
         --  to a repository. The answer is its last part.
         function Repository_End return Natural is
         begin
            if On_GitLab then
               for I in 2 .. Parts.Last_Index loop
                  if Parts (I) = "-" then
                     return I - 1;
                  end if;
               end loop;
               return Parts.Last_Index;
            end if;
            return 3;
         end Repository_End;

         --  The answer for the repository Parts (2 .. Repository_End) at a commit, tag or branch. In raw and tree a
         --  "+" in it is written %2B, and for GitLab a "/" %2F.
         function At_Ref (Ref : String) return JSON.Value is
            L    : Lists.Vector;
            Dir  : constant String := Without (Without_Start (Origin.Str ("subdir"), "./"), "/");
            function Repo return String is (Without (Join (L, "/"), ".git"));
            function Escaped (S : String) return String is (Replace (Replace (S, "+", "%2B"), "/", "%2F"));
         begin
            for I in 2 .. Repository_End loop
               L.Append (Parts (I));
            end loop;
            if not Is_Plain (Repo) or else not Is_Plain (Ref)
              or else (Dir /= "" and then not Is_Plain (Replace (Dir, " ", "_"))) then
               return Refuse ("its address is unusual: " & URL);
            end if;
            R.Set ("repo", Repo);
            R.Set ("ref", Ref);
            R.Set ("fixed", Is_Commit (Ref));
            R.Set ("dir", (if Dir = "." then "" else Dir));
            if On_GitLab then
               R.Set ("raw", GitLab_API & Escaped (Repo) & "/repository/blobs/");
               R.Set ("tree", GitLab_API & Escaped (Repo) & "/repository/tree?recursive=true&per_page=100&ref="
                 & Escaped (Ref));
               R.Set ("web", "https://gitlab.com/" & Repo & "/-/tree/" & Ref);
               return R;
            end if;
            R.Set ("raw", "https://raw.githubusercontent.com/" & Repo & "/" & Replace (Ref, "+", "%2B") & "/");
            R.Set ("tree", "https://api.github.com/repos/" & Repo & "/git/trees/" & Replace (Ref, "+", "%2B")
              & "?recursive=1");
            R.Set ("web", "https://github.com/" & Repo & "/tree/" & Ref);
            return R;
         end At_Ref;

         --  The name of the tag that an archive was made of
         function Without_Packing (File : String) return String is
           (Without (Without (Without (Without (Without (File, ".tar.gz"), ".tgz"), ".zip"), ".tar.xz"), ".tar.bz2"));

      begin
         --  What a manifest may give, by the parts of the address:
         --    github.com/owner/name[.git] with a commit
         --    github.com/owner/name/archive/[refs/tags/|refs/heads/]<tag>.tar.gz
         --    github.com/owner/name/releases/download/<tag>/<file>; the file itself is not read, only the tag
         --    gitlab.com/group[/group...]/name[.git] with a commit
         --    gitlab.com/group[/group...]/name/-/archive/<tag>/<file>
         R.Set ("host", (if not Starts (Plain, "http") then "" elsif On_GitLab then "gitlab.com" else Host));
         if not Starts (Plain, "http") then
            return Refuse ("its sources are at an address only its author can reach");
         elsif not On_GitLab and then Host not in "github.com" | "www.github.com" then
            return Refuse ("its sources are at " & Host & "; the page can only read crates from GitHub and gitlab.com");
         elsif Parts.Last_Index < 3 or else Repository_End < 3 then
            return Refuse ("its address is unusual: " & URL);
         elsif Is_Commit (Origin.Str ("commit")) then
            return At_Ref (Origin.Str ("commit"));
         elsif On_GitLab then
            if Parts.Last_Index = Repository_End + 4 and then Parts (Repository_End + 2) = "archive" then
               return At_Ref (Parts (Repository_End + 3));
            end if;
            return Refuse ("its address is unusual: " & URL);
         elsif Parts.Last_Index >= 5 and then Parts (4) = "archive" then
            return At_Ref (Without_Packing (Without_Start (Without_Start (Rest (5), "refs/tags/"), "refs/heads/")));
         elsif Parts.Last_Index = 7 and then Parts (4) = "releases" and then Parts (5) = "download" then
            return At_Ref (Parts (6));
         else
            return Refuse ("its address is unusual: " & URL);
         end if;
      end;
   end Locate;

end Origins;
