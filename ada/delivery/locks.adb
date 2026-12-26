--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

package body Locks is

   Head  : constant String := "{""note"": ""Written by the Ada Machine IDE: the crates from Alire, in the versions this project uses."",";

   --  Where the page reads sources, lists of files, and what it shows to the person; as Origins in ada/alire
   --  writes them
   Raw   : constant String := "https://raw.githubusercontent.com/";
   Trees : constant String := "https://api.github.com/repos/";
   Web   : constant String := "https://github.com/";

   function Text (Releases : JSON.Value) return String is
      T : Unbounded_String;
   begin
      Append (T, Head & ASCII.LF & " ""crates"": [" & ASCII.LF);
      for I in 1 .. Releases.Length loop
         Append (T, JSON.Image (Releases.Item (I)) & (if I < Releases.Length then "," else "") & ASCII.LF);
      end loop;
      Append (T, "]}" & ASCII.LF);
      return To_String (T);
   end Text;

   --  Only characters that mean nothing special in an address, and those in Also
   function Plain (S : String; Also : String := "") return Boolean is
     (S /= "" and then (for all C of S => C in 'a' .. 'z' | 'A' .. 'Z' | '0' .. '9' | '_' | '-' | '.'
                                          or else (for some A of Also => A = C)));

   --  "owner/name", which cannot lead out of its place
   function Is_Repository (S : String) return Boolean is
      Slashes : Natural := 0;
   begin
      for I in S'Range loop
         if S (I) = '/' then
            Slashes := Slashes + 1;
         elsif S (I) = '.' and then I < S'Last and then S (I + 1) = '.' then
            return False;
         end if;
      end loop;
      return Slashes = 1 and then Plain (S, "/") and then S (S'First) not in '/' | '.' and then S (S'Last) not in '/' | '.';
   end Is_Repository;

   --  A branch, tag or commit
   function Is_Ref (S : String) return Boolean is
     (Plain (S, "+/") and then S /= "."
      and then not (for some I in S'First .. S'Last - 1 => S (I) = '.' and then S (I + 1) = '.'));

   function Is_Commit (S : String) return Boolean is
     (S'Length = 40 and then (for all C of S => C in '0' .. '9' | 'a' .. 'f'));

   --  As in addresses of files, where "+" would be a space
   function Escaped (S : String) return String is
      T : Unbounded_String;
   begin
      for C of S loop
         Append (T, (if C = '+' then "%2B" else [1 => C]));
      end loop;
      return To_String (T);
   end Escaped;

   function Is_Text (V : JSON.Value; Name : String) return Boolean is (V.Get (Name).Kind in JSON.String_Kind);

   --  [{ name, ... }], where Also is text as well. A list that is missing is empty.
   function Is_List (V : JSON.Value; Also : String) return Boolean is
     (V.Is_Null or else (V.Kind in JSON.Array_Kind
      and then (for all I in 1 .. V.Length => V.Item (I).Kind in JSON.Object_Kind and then Is_Text (V.Item (I), "name")
                  and then (V.Item (I).Get (Also).Is_Null or else Is_Text (V.Item (I), Also)))));

   --  Has a release all members that the page and ada/alire rely on, each of the right kind, and is it a release
   --  from GitHub? The kinds come first, because reading a value of another kind raises an exception. The
   --  addresses are not taken apart: they have to be equal to those that follow from repo and ref.
   function Is_Fine (R : JSON.Value) return Boolean is
      O : constant JSON.Value := (if R.Kind in JSON.Object_Kind then R.Get ("origin") else JSON.Null_Value);
   begin
      if O.Kind not in JSON.Object_Kind or else O.Has ("refuse") or else R.Get ("name").Kind not in JSON.String_Kind
        or else R.Get ("version").Kind not in JSON.String_Kind or else R.Get ("depends").Kind not in JSON.Array_Kind
        or else O.Get ("repo").Kind not in JSON.String_Kind or else O.Get ("raw").Kind not in JSON.String_Kind
        or else O.Get ("tree").Kind not in JSON.String_Kind or else O.Get ("web").Kind not in JSON.String_Kind
        or else O.Get ("ref").Kind not in JSON.String_Kind or else O.Get ("fixed").Kind not in JSON.Boolean_Kind
      then
         return False;
      end if;

      --  From Is_Ref to Web, one place in all addresses: the page shows one of them, and loads from the others
      return Plain (R.Str ("name")) and then Plain (R.Str ("version"), "+") and then Is_Repository (O.Str ("repo"))
        and then Is_Ref (O.Str ("ref")) and then O.Bool ("fixed") = Is_Commit (O.Str ("ref"))
        and then O.Str ("raw") = Raw & O.Str ("repo") & "/" & Escaped (O.Str ("ref")) & "/"
        and then O.Str ("tree") = Trees & O.Str ("repo") & "/git/trees/" & Escaped (O.Str ("ref")) & "?recursive=1"
        and then O.Str ("web") = Web & O.Str ("repo") & "/tree/" & O.Str ("ref")
        and then Is_List (R.Get ("depends"), "set") and then Is_List (R.Get ("provides"), "version")
        and then Is_List (R.Get ("forbids"), "set") and then (R.Get ("sum").Is_Null or else Is_Text (R, "sum"));
   end Is_Fine;

   function Read (Text : String) return JSON.Value is
      Fine : constant JSON.Value := JSON.New_Array;
      File : JSON.Value;
   begin
      File := JSON.Parse (Text);
      if File.Kind in JSON.Object_Kind and then File.Get ("crates").Kind in JSON.Array_Kind then
         for I in 1 .. File.Get ("crates").Length loop
            if Is_Fine (File.Get ("crates").Item (I))
              and then not (for some J in 1 .. Fine.Length =>
                              Fine.Item (J).Str ("name") = File.Get ("crates").Item (I).Str ("name"))
            then
               Fine.Append (File.Get ("crates").Item (I));
            end if;
         end loop;
      end if;
      return Fine;
   exception
      when JSON.Format_Error => return JSON.New_Array;
   end Read;

end Locks;
