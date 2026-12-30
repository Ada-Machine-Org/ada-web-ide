--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Long_Texts;

package body Catalogue is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Texts;

   package Values is new Ada.Containers.Indefinite_Ordered_Maps (String, JSON.Value, "=" => JSON."=");

   --  All_Crates and Indexes are as Open got them; null before that, which counts as an empty list. By_Name refers to
   --  the same crates.
   All_Crates : JSON.Value := JSON.Null_Value;
   Indexes    : JSON.Value := JSON.Null_Value;
   By_Name    : Values.Map;
   Read       : Values.Map;                      --  crate=version -> release

   procedure Open (C : JSON.Value) is
   begin
      By_Name.Clear;
      Read.Clear;
      All_Crates := C.Get ("crates");
      Indexes := C.Get ("indexes");
      for I in 1 .. All_Crates.Length loop
         By_Name.Include (All_Crates.Item (I).Str ("n"), All_Crates.Item (I));
      end loop;
   end Open;

   function Has (Crate : String) return Boolean is (By_Name.Contains (Crate));

   function Versions_Of (Crate : String) return Lists.Vector is
      L : Lists.Vector;
   begin
      if Has (Crate) then
         for I in 1 .. By_Name (Crate).Get ("v").Length loop
            L.Append (By_Name (Crate).Get ("v").Item (I).Str);
         end loop;
      end if;
      return L;
   end Versions_Of;

   function Providers (Name : String) return Lists.Vector is
      L : Lists.Vector;
   begin
      for I in 1 .. All_Crates.Length loop
         declare
            P : constant JSON.Value := All_Crates.Item (I).Get ("p");
         begin
            if (for some J in 1 .. P.Length => P.Item (J).Str = Name) then
               L.Append (All_Crates.Item (I).Str ("n"));
            end if;
         end;
      end loop;
      return L;
   end Providers;

   --  Indexes have a folder for the first two letters: index/bi/bits/bits-1.0.0.toml
   function Address (Crate, Version : String) return String is
     (Indexes.Item (By_Name (Crate).Int ("x") + 1).Str ("raw") & "index/" & Crate (Crate'First .. Crate'First + 1)
       & "/" & Crate
      & "/" & Crate & "-" & Replace (Version, "+", "%2B") & ".toml");

   procedure Add (Release : JSON.Value) is
   begin
      Read.Include (Release.Str ("name") & "=" & Release.Str ("version"), Release);
   end Add;

   procedure Forget is
   begin
      Read.Clear;
   end Forget;

   function Release (Crate, Version : String) return JSON.Value is
     (if Read.Contains (Crate & "=" & Version) then Read (Crate & "=" & Version) else JSON.Null_Value);

   function Search (Text : String; Limit : Positive) return JSON.Value is

      type Hit is record
         Score, Place : Integer;
      end record;
      function "<" (L, R : Hit) return Boolean is (L.Score > R.Score
        or else (L.Score = R.Score and then L.Place < R.Place));
      package Hits is new Ada.Containers.Vectors (Positive, Hit);
      package Sorting is new Hits.Generic_Sorting;

      --  Names of crates have "_"; the words, tags, descriptions and licences are written that way too, so "cortex-m"
      --  finds cortex_m, and "apache-2.0" finds the licence.
      Words : constant Lists.Vector := Split (Replace (Lower (Trim (Text)), "-", "_"), ' ');
      Found : Hits.Vector;

      --  0 if one of the words is nowhere. Each word counts once, at the best place it is found: name, tag,
      --  description, licence. A crate the page can use starts with 3 instead of 1, so it comes first among equals.
      function Score (C : JSON.Value) return Natural is
         Name        : constant String := C.Str ("n");
         Description : constant String := Replace (Lower (C.Str ("d")), "-", "_");
         Tags        : constant JSON.Value := C.Get ("t");
         Sum         : Natural := (if C.Has ("w") then 1 else 3);
      begin
         for W of Words loop
            declare
               N : constant Natural :=
                 (if Name = W then 100 elsif Starts (Name, W) then 50 elsif Contains (Name, W) then 30
                  elsif (for some I in 1 .. Tags.Length => Replace (Lower (Tags.Item (I).Str), "-", "_") = W) then 25
                  elsif (for some I in 1 .. Tags.Length => Starts (Replace (Lower (Tags.Item (I).Str), "-", "_"),
                    W)) then 12
                  elsif Contains (" " & Description, " " & W) then 10 elsif Contains (Description, W) then 5
                  elsif Contains (Replace (Lower (C.Str ("l")), "-", "_"), W) then 4 else 0);
            begin
               if N = 0 then
                  return 0;
               end if;
               Sum := Sum + N;
            end;
         end loop;
         return Sum;
      end Score;

      R : constant JSON.Value := JSON.New_Object;
      A : constant JSON.Value := JSON.New_Array;
   begin
      for I in 1 .. All_Crates.Length loop
         declare
            N : constant Natural := Score (All_Crates.Item (I));
         begin
            if N > 0 and then All_Crates.Item (I).Get ("v").Length > 0 then
               Found.Append (Hit'(N, I));
            end if;
         end;
      end loop;
      Sorting.Sort (Found);
      for I in 1 .. Integer'Min (Limit, Found.Last_Index) loop
         declare
            C : constant JSON.Value := All_Crates.Item (Found (I).Place);
            O : constant JSON.Value := JSON.New_Object;
         begin
            O.Set ("name", C.Get ("n"));
            O.Set ("version", C.Get ("v").Item (1));
            O.Set ("description", C.Get ("d"));
            O.Set ("licenses", C.Get ("l"));
            O.Set ("why", C.Str ("w"));
            O.Set ("host", C.Str ("h"));
            A.Append (O);
         end;
      end loop;
      R.Set ("found", Found.Last_Index);
      R.Set ("crates", A);
      return R;
   end Search;

end Catalogue;
