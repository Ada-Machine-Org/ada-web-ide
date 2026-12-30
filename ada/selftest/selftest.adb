--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge; use Bridge;
with JSON.Files;

package body Selftest is

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      function Reversed return Bytes is
      begin
         return Back : Bytes (1 .. Data'Length) do
            for I in Back'Range loop
               Back (I) := Data (Data'Last + 1 - I);
            end loop;
         end return;
      end Reversed;
   begin
      if Name = "echo" then
         Answer (Reversed);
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
      elsif Name = "read" then
         return JSON.Files.Parse (Args.Str);
      elsif Name = "write" then
         return JSON."+" (JSON.Files.Image (Args));
      elsif Name = "same" then
         return JSON."+" (Args.Item (1).Same (Args.Item (2)));
      elsif Name = "nested" then
         return Result : JSON.Value do
            for I in 1 .. Args.Int loop
               declare
                  Outer : constant JSON.Value := JSON.New_Array;
               begin
                  Outer.Append (Result);
                  Result := Outer;
               end;
            end loop;
         end return;
      elsif Name = "infinite" then
         return JSON.To_Value (JSON."*" (JSON.Number'Last, Args.Num));
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Handler := Handle'Access;
end Selftest;
