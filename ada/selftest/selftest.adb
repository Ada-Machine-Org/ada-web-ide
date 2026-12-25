--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;
with JSON;

package body Selftest is

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      Back : Bytes (1 .. Data'Length);
   begin
      if Name = "echo" then
         for I in Back'Range loop
            Back (I) := Data (Data'Last + 1 - I);
         end loop;
         Answer (Back);
         return Args;
      elsif Name = "sum" then
         return R : constant JSON.Value := JSON.New_Object do
            declare
               Sum : Integer := 0;
            begin
               for I in 1 .. Args.Length loop
                  Sum := Sum + Args.Item (I).Int;
               end loop;
               R.Set ("sum", Sum);
            end;
         end return;
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Handler := Handle'Access;
end Selftest;
