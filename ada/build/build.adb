--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;
with Images;
with JSON;
with Kits;
with Plans;
with Programs;
with Reports;
with Runtimes;

package body Build is

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
   begin
      if Name = "next" then
         return Plans.Next (Args, Data);
      elsif Name = "start" then
         return Plans.Start (Args, Data);
      elsif Name = "forget" then
         Plans.Forget (Args.Int);
         return JSON.Null_Value;
      elsif Name = "kits" then
         return Kits.All_Kits;
      elsif Name = "kit_for" then
         return Kits.Kit_For (Args.Str ("target"), Args.Str ("profile"));
      elsif Name = "arguments" then
         return
           Kits.Compiler_Arguments (Args.Get ("kit"), Args.Get ("flags"), Args.Str ("path"), Args.Get ("more"));
      elsif Name = "messages" then
         return Reports.Messages (Args.Str);
      elsif Name = "frames" then
         return Images.Stack_Frames (Data);
      elsif Name = "files" then
         return Programs.Files (Args);
      elsif Name = "places" then
         return Programs.Places (Args, Data);
      elsif Name = "tasking" then
         return JSON."+" (Programs.Is_Tasking (Args, Data));
      elsif Name = "merge" then
         return Programs.Merge (Args);
      elsif Name = "doubtful" then
         return Programs.Doubtful;
      elsif Name = "misfit" then
         return Programs.Misfit (Args);
      elsif Name = "runtimes" then
         Runtimes.Set_Up (Args);
         return JSON.Null_Value;
      elsif Name = "state" then
         return Runtimes.State_Of (Args);
      elsif Name = "described" then
         return Runtimes.Described (Args);
      elsif Name = "compared" then
         return Runtimes.Compared (Args);
      elsif Name = "beyond" then
         return Runtimes.Beyond (Args);
      elsif Name = "switched" then
         return Runtimes.Switched (Args);
      elsif Name = "higher" then
         return Runtimes.Higher (Args);
      elsif Name = "behind" then
         return Runtimes.Behind (Args);
      elsif Name = "reasons" then
         return Runtimes.Reasons (Args);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
   end Handle;

begin
   Handler := Handle'Access;
end Build;
