--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Storage.Addresses;
with Storage.Layout;
with Storage.Merges; use Storage.Merges;
with Storage.Strings; use Storage.Strings;

package body Storage is

   --  The call "merge", see the specification
   function Merge (Args : JSON.Value) return JSON.Value is
      Docs      : constant JSON.Value := JSON.New_Object;
      Conflicts : constant JSON.Value := JSON.New_Array;
      Theirs    : constant JSON.Value := JSON.New_Array;
      Settings  : constant JSON.Value := JSON.New_Object;
      Choices   : constant JSON.Value := (if Args.Get ("choices").Is_Null then JSON.New_Object else Args.Get ("choices"));

      --  Which side the person took, or "" after noting the conflict
      function Choice (Key, Id, Name : String; Ours, Theirs : JSON.Value) return String is
         C : constant JSON.Value := JSON.New_Object;
      begin
         if Choices.Str (Key) in "ours" | "theirs" then
            return Choices.Str (Key);
         end if;
         C.Set ("key", Key);
         C.Set ("id", Id);
         C.Set ("name", Name);
         C.Set ("ours", Ours);
         C.Set ("theirs", Theirs);
         Conflicts.Append (C);
         return "";
      end Choice;

      --  Whole documents first: only if all three versions exist and all differ, their texts have to be merged.
      --  One that a side removed while the other changed it is a conflict as a whole, and so is one that both
      --  added differently.
      procedure Merge_Doc (D : JSON.Value) is
         Id    : constant String := D.Str ("id");
         Base  : constant JSON.Value := D.Get ("base");
         Ours  : constant JSON.Value := D.Get ("ours");
         Other : constant JSON.Value := D.Get ("theirs");

         function Same (X, Y : JSON.Value) return Boolean is
           (X.Is_Null = Y.Is_Null and then (X.Is_Null or else X.Str = Y.Str));

         procedure Keep (V : JSON.Value) is
         begin
            if not V.Is_Null then
               Docs.Set (Id, V);
            end if;
         end Keep;
      begin
         if not Same (Base, Other) then
            Theirs.Append (JSON."+" (Id));
         end if;
         if Same (Ours, Other) or else Same (Base, Other) then
            Keep (Ours);
         elsif Same (Base, Ours) then
            Keep (Other);
         elsif Base.Is_Null or else Ours.Is_Null or else Other.Is_Null then
            Keep (if Choice (Id, Id, "", Ours, Other) = "theirs" then Other else Ours);
         else
            declare
               Text : Unbounded_String;
               N    : Natural := 0;
            begin
               for P of By_Declarations (Base.Str, Ours.Str, Other.Str) loop
                  if P.Conflict then
                     N := N + 1;
                     Append (Text, (if Choice (Id & "/" & Trimmed (N'Image), Id, To_String (P.Name), JSON."+" (To_String (P.Ours)),
                                               JSON."+" (To_String (P.Theirs))) = "theirs" then P.Theirs else P.Ours));
                  else
                     Append (Text, P.Text);
                  end if;
               end loop;
               Docs.Set (Id, To_String (Text));
            end;
         end if;
      end Merge_Doc;

      --  Each setting on its own. Without a base theirs takes its place: then nothing counts as changed by them, and
      --  ours stay, except that the releases in "lock" are joined.
      procedure Merge_Settings (S : JSON.Value) is
         Base  : constant JSON.Value := (if S.Get ("base").Is_Null then S.Get ("theirs") else S.Get ("base"));
         Ours  : constant JSON.Value := S.Get ("ours");
         Other : constant JSON.Value := S.Get ("theirs");

         --  Targets or crates, merged as sets: ours without those that the other side removed, then those that it added
         function List (Name : String) return JSON.Value is
            B : constant String_Vectors.Vector := To_Vector (Base.Get (Name));
            T : constant String_Vectors.Vector := To_Vector (Other.Get (Name));
            R : String_Vectors.Vector;
         begin
            for X of To_Vector (Ours.Get (Name)) loop
               if T.Contains (X) or else not B.Contains (X) then
                  R.Append (X);
               end if;
            end loop;
            for X of T loop
               if not B.Contains (X) and then not R.Contains (X) then
                  R.Append (X);
               end if;
            end loop;
            return To_JSON (R);
         end List;

         --  { path : text }. The IDE changes these files only to follow the settings, so what somebody else wrote wins.
         function Entries (Name : String) return JSON.Value is
            B : constant JSON.Value := (if Base.Get (Name).Is_Null then JSON.New_Object else Base.Get (Name));
            O : constant JSON.Value := (if Ours.Get (Name).Is_Null then JSON.New_Object else Ours.Get (Name));
            T : constant JSON.Value := (if Other.Get (Name).Is_Null then JSON.New_Object else Other.Get (Name));
            R : constant JSON.Value := JSON.New_Object;
         begin
            for I in 1 .. O.Length loop
               if JSON.Image (T.Get (O.Name (I))) = JSON.Image (B.Get (O.Name (I))) then
                  R.Set (O.Name (I), O.Item (I));
               end if;
            end loop;
            for I in 1 .. T.Length loop
               if JSON.Image (T.Item (I)) /= JSON.Image (B.Get (T.Name (I))) then
                  R.Set (T.Name (I), T.Item (I));
               end if;
            end loop;
            return R;
         end Entries;

         --  Crates from Alire in the versions of the other side, plus those that only this side has. Adding a crate
         --  works out new ones.
         function Releases return JSON.Value is
            R : constant JSON.Value := JSON.New_Array;
            T : constant JSON.Value := Other.Get ("lock");
            O : constant JSON.Value := Ours.Get ("lock");
         begin
            for I in 1 .. T.Length loop
               R.Append (T.Item (I));
            end loop;
            for I in 1 .. O.Length loop
               if not (for some K in 1 .. T.Length => T.Item (K).Str ("name") = O.Item (I).Str ("name")) then
                  R.Append (O.Item (I));
               end if;
            end loop;
            return R;
         end Releases;
      begin
         --  If each side removed what the other one kept, no target is left. A project needs one, so ours stay.
         Settings.Set ("targets", (if List ("targets").Length = 0 then Ours.Get ("targets") else List ("targets")));
         Settings.Set ("crates", List ("crates"));
         Settings.Set ("ci", Entries ("ci"));
         Settings.Set ("lock", Releases);
         if Ours.Str ("runtime") = Other.Str ("runtime") or else Base.Str ("runtime") = Other.Str ("runtime") then
            Settings.Set ("runtime", Ours.Get ("runtime"));
         elsif Base.Str ("runtime") = Ours.Str ("runtime") then
            Settings.Set ("runtime", Other.Get ("runtime"));
         else
            Settings.Set
              ("runtime", (if Choice ("runtime", "", "Runtime", Ours.Get ("runtime"), Other.Get ("runtime")) = "theirs"
                           then Other.Get ("runtime") else Ours.Get ("runtime")));
         end if;
      end Merge_Settings;

   begin
      for I in 1 .. Args.Get ("docs").Length loop
         Merge_Doc (Args.Get ("docs").Item (I));
      end loop;
      Merge_Settings (Args.Get ("settings"));
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("docs", Docs);
         R.Set ("settings", Settings);
         R.Set ("conflicts", Conflicts);
         R.Set ("theirs", Theirs);
      end return;
   end Merge;

   function Handle (Name : String; Args : JSON.Value; Data : Bridge.Bytes) return JSON.Value is
      pragma Unreferenced (Data);
   begin
      if Name = "address" then
         return Addresses.Repository (Args.Str ("text"));
      elsif Name = "branch" then
         return JSON."+" (Addresses.Branch_Problem (Args.Str ("name")));
      elsif Name = "projects" then
         return Layout.Projects (Args);
      elsif Name = "wanted" then
         return Layout.Wanted (Args);
      elsif Name = "read" then
         return Layout.Read (Args);
      elsif Name = "plan" then
         return Layout.Plan (Args);
      elsif Name = "merge" then
         return Merge (Args);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Bridge.Handler := Handle'Access;
end Storage;
