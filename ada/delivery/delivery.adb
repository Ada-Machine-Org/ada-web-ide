--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Characters.Handling; use Ada.Characters.Handling;
with Ada.Strings.Unbounded;   use Ada.Strings.Unbounded;
with Archives;
with Bridge;                  use Bridge;
with JSON;
with Locks;
with Long_Texts;
with Manifests;               use Manifests;
with Projects;                use Projects;
with Scripts;                 use Scripts;

package body Delivery is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   --  The call "derive". Each hoster has one CI file, at a path of its own; a project may have several of them.
   function Derive (P : Project) return JSON.Value is
      Files  : constant JSON.Value := JSON.New_Object;
      Edited : constant JSON.Value := JSON.New_Array;
      Other  : constant JSON.Value := JSON.New_Object;
      CI     : constant JSON.Value := P.Get ("ci");
      Found  : Boolean;
      Folder : Text;
   begin
      Files.Set ("alire.toml", Shared_Manifest (P));
      Files.Set (Crate (P) & ".gpr", Shared_Project (P));
      Files.Set ("ada-machine.sh", Build_Script (P));
      Files.Set (".gitignore", Scripts.Ignore);
      if P.Get ("lock").Length > 0 then
         Files.Set (Locks.File, Locks.Text (P.Get ("lock")));
      end if;
      for B in Boards loop
         if Selected (P) (B) then
            declare
               Folder : constant String := "boards/" & Id (B) & "/";
            begin
               Files.Set (Folder & "alire.toml", Board_Manifest (P, B));
               Files.Set (Folder & Crate (P, B) & ".gpr", Board_Project (P, B));
               if B = ESP32C3 then
                  Files.Set (Folder & "jorvik.adc", Jorvik);
               end if;
            end;
         end if;
      end loop;
      for H in Hosters loop
         if CI.Has (Path (H)) then
            Find_Other (CI.Str (Path (H)), P, Found, Folder);
            if Found then
               Other.Set (Path (H), To_String (Folder));
            end if;
            if Is_Edited (CI.Str (Path (H))) then
               Files.Set (Path (H), CI.Str (Path (H)));
               Edited.Append (JSON."+" (Path (H)));
            elsif Found then
               Files.Set (Path (H), CI.Str (Path (H)));
            else
               Files.Set (Path (H), Template (P, H));
            end if;
         end if;
      end loop;
      return R : constant JSON.Value := JSON.New_Object do
         R.Set ("files", Files);
         R.Set ("edited", Edited);
         R.Set ("other", Other);
         R.Set ("crate", Crate (P));
      end return;
   end Derive;

   --  Answers one call, see the specification. No call takes bytes; only "zip" gives some back.
   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      pragma Unreferenced (Data);
      R : JSON.Value;
   begin
      if Name = "derive" then
         return Derive (Args);
      elsif Name = "ci" then
         R := JSON.New_Object;
         R.Set ("path", Path (Hosters'Value (Long_Texts.Start (Args.Str ("hoster")))));
         R.Set ("text", Template (Args.Get ("project"), Hosters'Value (Long_Texts.Start (Args.Str ("hoster")))));
      elsif Name = "hosters" then
         R := JSON.New_Array;
         for H in Hosters loop
            declare
               One : constant JSON.Value := JSON.New_Object;
            begin
               One.Set ("id", To_Lower (H'Image));
               One.Set ("name", Scripts.Name (H));
               One.Set ("path", Path (H));
               R.Append (One);
            end;
         end loop;
      elsif Name = "lock" then
         return Locks.Read (Args.Str);
      elsif Name = "zip" then
         Answer (Archives.Zip (Args.Get ("files"), Args.Str ("folder")));
      else
         raise Constraint_Error with "no call " & Name;
      end if;
      return R;
   end Handle;

begin
   Handler := Handle'Access;
end Delivery;
