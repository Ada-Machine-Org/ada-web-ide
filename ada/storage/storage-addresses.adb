--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Long_Texts;
with Storage.Strings; use Storage.Strings;

package body Storage.Addresses is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   --  The answer { error }
   function Failed (Message : String) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("error", Message);
      end return;
   end Failed;

   --  S without the prefix, if it has it. Capitals do not matter in what is cut off: a scheme or the start of a host.
   --  Prefix is in lower case.
   function After (S, Prefix : String) return String is
     (if Starts (Lower (S), Prefix) then S (S'First + Prefix'Length .. S'Last) else S);

   function Up_To (S : String; Stop : Character) return String is
   begin
      for I in S'Range loop
         if S (I) = Stop then
            return S (S'First .. I - 1);
         end if;
      end loop;
      return S;
   end Up_To;

   --  A part of the path to a repository. "." and ".." would lead to another place in the address of the API.
   function Is_Name (S : String) return Boolean is
     (S /= "" and then S not in "." | ".." and then (for all C of S => C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '.' | '_' | '-'));

   --  All forms are brought to one, a list of parts: host, owner, ..., name, and what follows. On GitHub the name is
   --  always the third part; on GitLab groups may be nested, and "-" separates the path of the repository from the
   --  page within it.
   function Repository (Text : String) return JSON.Value is
      Plain : constant String := Up_To (Up_To (Trimmed (Text), '?'), '#');
      Web   : constant String := After (After (After (Plain, "https://"), "http://"), "ssh://");
      Ssh   : constant Boolean := Starts (Lower (Web), "git@");
      Path  : String := After (After (Web, "git@"), "www.");
      Parts : String_Vectors.Vector;
      Last  : Natural;                                      --  of the parts that name the repository
      Repo  : JSON.Value := JSON.Null_Value;
   begin
      if Ssh then
         for C of Path loop
            if C = ':' then
               C := '/';
               exit;
            end if;
         end loop;
      end if;
      for Part of Split (Path, '/') loop
         if Part /= "" then
            Parts.Append (Part);
         end if;
      end loop;
      if Web = Plain and then not Ssh and then Natural (Parts.Length) = 2
        and then (for all C of Parts (1) => C /= '.')
      then
         --  owner/name; a host has a point in it, or a scheme or git@ before it
         Parts.Prepend ("github.com");
      end if;
      if Parts.Is_Empty or else Lower (Parts (1)) not in "github.com" | "gitlab.com" then
         return Failed ("Enter the address of a repository on github.com or gitlab.com. Other hosts are not supported.");
      end if;
      declare
         Host : constant String := Lower (Parts (1));
      begin
         Last := (if Host = "github.com" then Integer'Min (3, Parts.Last_Index)
                  elsif Parts.Contains ("-") then Parts.Find_Index ("-") - 1 else Parts.Last_Index);
         if Last < 3 then
            return Failed ("The address has to name the owner and the repository: https://" & Host & "/owner/name");
         end if;
         for I in 2 .. Last loop
            declare
               Name : constant String := Long_Texts.Choice (I = Last, Without (Parts (I), ".git"), Parts (I));
            begin
               if not Is_Name (Name) then
                  return Failed ("This is not the address of a repository.");
               end if;
               Repo := JSON."+" ((if I = 2 then "" else Repo.Str & "/") & Name);
            end;
         end loop;
         return R : constant JSON.Value := JSON.New_Object do
            R.Set ("host", Host);
            R.Set ("repo", Repo);
            declare
               From : constant Positive := Last + (if Host = "github.com" then 1 else 2);
               Rest : JSON.Value := JSON."+" ("");
            begin
               if From < Parts.Last_Index and then Parts (From) = "tree" then
                  for I in From + 1 .. Parts.Last_Index loop
                     Rest := JSON."+" (Join (Rest.Str, Parts (I)));
                  end loop;
               end if;
               R.Set ("rest", Rest);
            end;
         end return;
      end;
   end Repository;

   function Branch_Problem (Name : String) return String is
   begin
      if Name = "" then
         return "Enter the name of a branch.";
      elsif Name in "@" | "HEAD" or else Starts (Name, "-") or else Starts (Name, "/") or else Ends (Name, "/") or else Ends (Name, ".")
        or else (for some C of Name => C <= ' ' or else C in '~' | '^' | ':' | '?' | '*' | '[' | '\' | Character'Val (127))
        or else Find (Name, "..", Name'First) > 0 or else Find (Name, "//", Name'First) > 0 or else Find (Name, "@{", Name'First) > 0
        or else (for some Part of Split (Name, '/') => Starts (Part, ".") or else Ends (Part, ".lock"))
      then
         return """" & Name & """ cannot be the name of a branch. Use letters, digits, - and /.";
      end if;
      return "";
   end Branch_Problem;

end Storage.Addresses;
