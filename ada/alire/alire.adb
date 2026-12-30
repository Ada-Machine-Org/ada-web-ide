--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Exceptions;
with Bridge;     use Bridge;
with Catalogue;
with Git_Blob;
with JSON;
with Releases;
with Solver;
with Sources;
with TOML;
with Versions;

package body Alire is

   use type JSON.Value;

   --  Manifests and settings are all read for this one system.
   System : constant JSON.Value := Releases.Default_System;

   --  The calls are listed in the package specification.
   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
   begin
      if Name = "toml" then
         return TOML.Parse (To_String (Data));
      elsif Name = "open" then
         Catalogue.Open (Args);
         return JSON.Null_Value;
      elsif Name = "search" then
         return Catalogue.Search (Args.Str ("text"), Args.Int ("limit", 40));
      elsif Name = "read" then                  --  a manifest -> a release, which the solver knows from now on
         return R : constant JSON.Value := Releases.Read (TOML.Parse (To_String (Data)), System) do
            if R.Str ("name") /= Args.Str ("name", R.Str ("name"))
              or else R.Str ("version") /= Args.Str ("version", R.Str ("version")) then
               raise Constraint_Error with "this is the manifest of " & R.Str ("name") & " " & R.Str ("version");
            end if;
            Catalogue.Add (R);
         end return;
      elsif Name = "known" then                 --  a release that was read earlier
         Catalogue.Add (Args);
         return JSON.Null_Value;
      elsif Name = "forget" then                --  releases that were known: those of a lock belong to its project only
         Catalogue.Forget;
         return JSON.Null_Value;
      elsif Name = "solve" then
         return Solver.Solve (Args.Get ("roots"), Args);
      elsif Name = "plan" then
         return Sources.Plan (Args.Get ("release"), Args.Get ("releases"), System, Args.Get ("tree"),
           Args.Get ("files"), Args.Get ("taken"));
      elsif Name = "blob" then                  --  the name git gives these bytes
         return +Git_Blob.Name (Data);
      elsif Name = "matches" then
         return +Versions.Is_In (Args.Str ("version"), Args.Str ("set"));
      elsif Name = "before" then
         return +Versions.Is_Less (Args.Str ("left"), Args.Str ("right"));
      elsif Name = "caret" then
         return +Versions.Caret (Args.Str ("version"));
      end if;
      raise Constraint_Error with "no call " & Name;
   exception
      when E : TOML.Error | Releases.Error | Versions.Error => raise Constraint_Error
        with Ada.Exceptions.Exception_Message (E);
   end Handle;

begin
   Handler := Handle'Access;
end Alire;
