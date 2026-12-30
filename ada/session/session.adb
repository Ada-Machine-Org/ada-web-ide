--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Deallocation;
with Bridge; use Bridge;
with JSON;
with Connections;
with Merging;

package body Session is

   use type Merging.Replica_Access;

   procedure Free is new Ada.Unchecked_Deallocation (Merging.Replica, Merging.Replica_Access);

   --  A page needs one copy. Tests have several people in one place.
   Copies : array (1 .. 16) of Merging.Replica_Access;

   function New_Copy return Positive is
   begin
      for I in Copies'Range loop
         if Copies (I) = null then
            Copies (I) := new Merging.Replica;
            return I;
         end if;
      end loop;
      raise Merging.Refused with "too many sessions";
   end New_Copy;

   --  Frees the copy, whose number may be given to another one from now on.
   procedure Close (I : Positive) is
   begin
      --  Gives its documents back.
      Merging.Start (Copies (I).all, Merging.Host);
      Free (Copies (I));
   end Close;

   --  See the package specification for the calls. Those that need no copy come first.
   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      pragma Unreferenced (Data);
      I : Positive;
   begin
      if Name = "essence" then
         return Connections.Essence (Args.Str ("description"));
      elsif Name = "description" then
         return JSON."+" (Connections.Description (Args.Get ("essence"), Args.Bool ("offer")));
      elsif Name = "shown" then
         return JSON."+" (Connections.Shown_Name (Args.Str ("name")));
      elsif Name = "fits" then
         return Merging.Fits (Args);
      elsif Name = "new" or else Name = "open" then
         I := New_Copy;
         begin
            if Name = "new" then
               Merging.Start (Copies (I).all, Args.Int ("me"));
            else
               Merging.Open (Copies (I).all, Args.Get ("state"), Args.Int ("me"));
            end if;
         exception
            when others =>
               --  The page never learns this number.
               Close (I);
               raise;
         end;
         return JSON."+" (I);
      end if;

      I := Args.Int ("copy");
      if I not in Copies'Range or else Copies (I) = null then
         raise Merging.Refused with "no such session";
      end if;
      declare
         R : Merging.Replica renames Copies (I).all;
      begin
         if Name = "edit" then
            return Merging.Edit (R, Args);
         elsif Name = "receive" then
            return Merging.Receive (R, Args.Get ("change"), Args.Int ("from"));
         elsif Name = "undo" then
            return Merging.Undo (R, Args.Bool ("redo"));
         elsif Name = "allow" then
            Merging.Allow (R, Args.Int ("who"), Args.Bool ("edit"));
         elsif Name = "state" then
            return Merging.State (R);
         elsif Name = "docs" then
            return Merging.Docs (R);
         elsif Name = "settings" then
            return Merging.Settings (R);
         elsif Name = "patch" then
            return Merging.Patch (R, Args.Int ("doc"), Args.Get ("atoms"));
         elsif Name = "stamps" then
            return Merging.Stamps (R, Args.Int ("doc"), Args.Get ("at"));
         elsif Name = "places" then
            return Merging.Places (R, Args.Int ("doc"), Args.Get ("at"));
         elsif Name = "compact" then
            Merging.Compact (R);
         elsif Name = "size" then
            return Merging.Size (R);
         elsif Name = "close" then
            Close (I);
         else
            raise Constraint_Error with "no call " & Name;
         end if;
      end;
      return JSON.Null_Value;
   end Handle;

begin
   Handler := Handle'Access;
end Session;
