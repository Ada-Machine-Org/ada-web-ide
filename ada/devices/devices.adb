--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge; use Bridge;
with Devices.Monitor;
with Devices.Picoboot;
with Devices.STK500;

package body Devices is

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      Id : constant Natural := (if JSON."=" (Args.Kind, JSON.Object_Kind) then Args.Int ("id") else 0);
   begin
      if Name = "stk500.start" then
         return JSON."+" (STK500.Start (Data));
      elsif Name = "stk500.next" then
         return STK500.Next (Id, Args.Str ("event"), Data);
      elsif Name = "stk500.end" then
         STK500.Forget (Id);
      elsif Name = "picoboot.start" then
         return JSON."+" (Picoboot.Start (Data, Args.Int ("room")));
      elsif Name = "picoboot.next" then
         return Picoboot.Next (Id, Args.Str ("event"), Args.Str ("message"), Data);
      elsif Name = "picoboot.end" then
         Picoboot.Forget (Id);
      elsif Name = "monitor.start" then
         return JSON."+" (Monitor.Start (Args));
      elsif Name = "monitor.feed" then
         return Monitor.Feed (Id, Args.Int ("quiet"), Data);
      elsif Name = "monitor.end" then
         Monitor.Forget (Id);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
      return JSON.Null_Value;
   end Handle;

begin
   Handler := Handle'Access;
end Devices;
