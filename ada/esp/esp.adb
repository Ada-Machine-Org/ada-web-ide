--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;
with JSON;
with Esp_Image;
with Esp_Loader;

package body Esp is

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
   begin
      if Name = "image" then
         return Esp_Image.Build (Data);
      elsif Name = "start" then
         return Esp_Loader.Start (Data, Usb => Args.Bool ("usb"));
      elsif Name = "next" then
         return Esp_Loader.Next (Data, Elapsed => Args.Int ("ms"), Gone => Args.Bool ("gone"));
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Handler := Handle'Access;
end Esp;
