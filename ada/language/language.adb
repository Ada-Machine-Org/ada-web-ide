--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;
use Bridge;
with Excerpts;
with JSON;
with Layout;
with Model;
with Output;
with Project_Calls;
with Syntax;
with Tokens;
with World_Calls;
with Worlds;

package body Language is

   Current : Syntax.Tree;  --  of the text of this call; kept only so that its lists need not be allocated anew

   --  Lexes the text of the call into Current; Parse also makes its tree. Text is laid over the bytes, which saves a
   --  copy; Tokens.Read makes its own.
   procedure Read (Data : Bytes) is
      Text : String (1 .. Data'Length) with Import, Address => Data'Address;
   begin
      Tokens.Read (Current.Source, (if Data'Length = 0 then "" else Text));
   end Read;

   procedure Parse (Data : Bytes) is
      Text : String (1 .. Data'Length) with Import, Address => Data'Address;
   begin
      Syntax.Parse (Current, (if Data'Length = 0 then "" else Text));
   end Parse;

   Edits    : Layout.Edits;
   Declared : Model.Declarations_Of_Unit;

   --  The edits as numbers, three for each, and what they insert as one string; null if the text has a syntax error.
   --  Layout inserts only ASCII, so Length in bytes is also the length in the JavaScript string.
   function Format (Args : JSON.Value) return JSON.Value is
   begin
      if not Layout.Can_Format (Current) then
         return JSON.Null_Value;
      end if;
      Layout.Format (Current, Args.Item (1).Int, Args.Item (2).Int, Edits);
      for I in 0 .. Edits.List.Count - 1 loop
         Output.Put (Edits.List.Data (I).From_Unit);
         Output.Put (Edits.List.Data (I).To_Unit);
         Output.Put (Edits.List.Data (I).Length);
      end loop;
      Output.Send;
      if Edits.Inserted.Count = 0 then
         return JSON."+" ("");
      end if;
      declare
         Inserted : String (1 .. Edits.Inserted.Count) with Import, Address => Edits.Inserted.Data (0)'Address;
      begin
         return JSON."+" (Inserted);
      end;
   end Format;

   Shown : Excerpts.Excerpt;

   --  The declaration of a symbol of the text as one string, and the tokens it consists of
   function Declaration (Args : JSON.Value) return JSON.Value is
      Symbol : constant Integer := Args.Item (1).Int;
   begin
      Model.Declare_All (Current, Declared);
      if Symbol not in 0 .. Declared.Symbols.Count - 1 then
         raise Constraint_Error with "no symbol" & Symbol'Image;
      end if;
      Excerpts.Declaration_Of (Current, Declared, Symbol, Args.Item (2).Int, Shown);
      for I in 0 .. Shown.Origin.Count - 1 loop
         Output.Put (Shown.Origin.Data (I));
      end loop;
      Output.Send;
      if Shown.Text.Count = 0 then
         return JSON."+" ("");
      end if;
      declare
         Text : String (1 .. Shown.Text.Count) with Import, Address => Shown.Text.Data (0)'Address;
      begin
         return JSON."+" (Text);
      end;
   end Declaration;

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
   begin
      Output.Integer_Lists.Clear (Output.Numbers);  --  an exception may have left some
      if Name = "keywords" then
         return List : constant JSON.Value := JSON.New_Array do
            for W in Tokens.Keywords loop
               List.Append (JSON."+" (Tokens.Image (W)));
            end loop;
         end return;
      elsif Name = "names" then  --  of package Standard, and of the libraries that come with a compiler
         return List : constant JSON.Value := JSON.New_Array do
            List.Append (JSON."+" (Worlds.Standard_Names));
            List.Append (JSON."+" (Worlds.Predefined_Names));
         end return;
      elsif World_Calls.Is_Call (Name) then  --  it leaves its integers in Output.Numbers
         declare
            Text   : String (1 .. Data'Length) with Import, Address => Data'Address;
            Result : constant JSON.Value := World_Calls.Handle (Name, Args, (if Data'Length = 0 then "" else Text));
         begin
            Output.Send;
            return Result;
         end;
      elsif Project_Calls.Is_Call (Name) then
         declare
            Text   : String (1 .. Data'Length) with Import, Address => Data'Address;
            Result : constant JSON.Value :=
              Project_Calls.Handle (Name, Args, (if Data'Length = 0 then "" else Text));
         begin
            Output.Send;
            return Result;
         end;
      elsif Name = "lex" then
         Read (Data);
         Output.Put (Current.Source);
      elsif Name = "parse" then
         Parse (Data);
         Output.Put (Current);
      elsif Name = "declare" then  --  as parse, and what the text declares
         Parse (Data);
         Output.Put (Current);
         Model.Declare_All (Current, Declared);
         Output.Put (Declared);
      elsif Name = "format" then
         Parse (Data);
         return Format (Args);
      elsif Name = "declaration" then
         Parse (Data);
         return Declaration (Args);
      else
         raise Constraint_Error with "no call " & Name;
      end if;
      Output.Send;
      return Output.Problems (Current.Source);
   end Handle;

begin
   Handler := Handle'Access;
end Language;
