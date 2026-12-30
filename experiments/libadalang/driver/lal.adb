--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

with Bridge;                use Bridge;
with JSON;

with Langkit_Support.Diagnostics;
with Langkit_Support.Errors;
with Langkit_Support.Slocs; use Langkit_Support.Slocs;
with Langkit_Support.Text;  use Langkit_Support.Text;
with Libadalang.Analysis;   use Libadalang.Analysis;
with Libadalang.Common;     use Libadalang.Common;
with Libadalang.Unit_Files;

package body Lal is

   package File_Maps is new Ada.Containers.Indefinite_Hashed_Maps
     (String, Unbounded_String, Ada.Strings.Hash, "=");
   Files   : File_Maps.Map;               --  every source there is, by file name: its unit's name with hyphens
   Context : Analysis_Context := No_Analysis_Context;

   ---------------------------------------------------------------------------------------------------------------------
   --  Units from memory

   type Memory_Provider is new Unit_Provider_Interface with null record;
   overriding function Get_Unit_Filename
     (Provider : Memory_Provider; Name : Text_Type; Kind : Analysis_Unit_Kind) return String
   is (Libadalang.Unit_Files.File_From_Unit (Name, Kind));
   overriding function Get_Unit
     (Provider : Memory_Provider;
      Context  : Analysis_Context'Class;
      Name     : Text_Type;
      Kind     : Analysis_Unit_Kind;
      Charset  : String := "";
      Reparse  : Boolean := False) return Analysis_Unit'Class;
   overriding procedure Release (Provider : in out Memory_Provider) is null;

   function Load (Name : String; Again : Boolean := False) return Analysis_Unit is
      At_File : constant File_Maps.Cursor := Files.Find (Name);
   begin
      if not Again and then Context.Has_Unit (Name) then
         return Context.Get_From_File (Name);
      elsif File_Maps.Has_Element (At_File) then
         return Context.Get_From_Buffer (Name, "utf-8", File_Maps.Element (At_File));
      else
         return Context.Get_With_Error (Name, To_Text ("no such unit"), "utf-8");
      end if;
   end Load;

   overriding function Get_Unit
     (Provider : Memory_Provider;
      Context  : Analysis_Context'Class;
      Name     : Text_Type;
      Kind     : Analysis_Unit_Kind;
      Charset  : String := "";
      Reparse  : Boolean := False) return Analysis_Unit'Class
   is (Load (Provider.Get_Unit_Filename (Name, Kind)));

   ---------------------------------------------------------------------------------------------------------------------
   --  Answers

   --  The simple name at the end of a defining name: Rate in Climate.Rate
   function Last_Name (N : Name'Class) return Name is
     (if N.Kind in Ada_Defining_Name_Range then Last_Name (N.As_Defining_Name.F_Name)
      elsif N.Kind = Ada_Dotted_Name then N.As_Dotted_Name.F_Suffix.As_Name
      else N.As_Name);

   procedure Add_Place (To : JSON.Value; N : Ada_Node'Class) is
      Start : constant Source_Location := Start_Sloc (N.Sloc_Range);
   begin
      To.Append (JSON."+" (Integer (Start.Line)));
      To.Append (JSON."+" (Integer (Start.Column)));
   end Add_Place;

   function Declaration (N : Name'Class) return Defining_Name is
      D : constant Defining_Name :=
        (if N.P_Is_Defining then N.P_Enclosing_Defining_Name else N.P_Referenced_Defining_Name);
   begin
      return (if D.Is_Null then D else D.P_Canonical_Part);
   end Declaration;

   type Totals is record
      Names, Resolved, Failed, Errors : Natural := 0;
   end record;

   --  Every simple name in a unit: line, column, and its declaration's file, line, column; or line, column, message
   procedure Resolve (Unit : Analysis_Unit; Into : JSON.Value; T : in out Totals) is
      function Visit (N : Ada_Node'Class) return Visit_Status is
         R : JSON.Value;
      begin
         if N.Kind in Ada_Identifier | Ada_Char_Literal | Ada_String_Literal
           and then (N.Kind /= Ada_String_Literal
                     or else N.Parent.Kind in Ada_Defining_Name_Range | Ada_End_Name | Ada_Call_Expr_Range)
         then
            T.Names := T.Names + 1;
            if not Into.Is_Null then
               R := JSON.New_Array;
               Add_Place (R, N);
            end if;
            begin
               declare
                  D : constant Defining_Name := Declaration (N.As_Name);
               begin
                  if D.Is_Null then
                     T.Failed := T.Failed + 1;
                  else
                     T.Resolved := T.Resolved + 1;
                     if not Into.Is_Null then
                        R.Append (JSON."+" (D.Unit.Get_Filename));
                        Add_Place (R, Last_Name (D));
                     end if;
                  end if;
               end;
            exception
               when E : Langkit_Support.Errors.Property_Error =>
                  T.Errors := T.Errors + 1;
                  if not Into.Is_Null then
                     R.Append (JSON."+" (Ada.Exceptions.Exception_Message (E)));
                  end if;
            end;
            if not Into.Is_Null then
               Into.Append (R);
            end if;
         end if;
         return Libadalang.Common.Into;
      end Visit;
   begin
      if not Unit.Root.Is_Null then
         Unit.Root.Traverse (Visit'Access);
      end if;
   end Resolve;

   function Errors_Of (Unit : Analysis_Unit) return JSON.Value is
   begin
      return R : constant JSON.Value := JSON.New_Array do
         for D of Unit.Diagnostics loop
            R.Append (JSON."+" (Langkit_Support.Diagnostics.To_Pretty_String (D)));
         end loop;
      end return;
   end Errors_Of;

   function Handle (Name : String; Args : JSON.Value; Data : Bytes) return JSON.Value is
      Result : constant JSON.Value := JSON.New_Object;
   begin
      if Name = "open" then               --  { files: [name, length, ...] } with their contents one after the other
         Files.Clear;
         declare
            Next : Positive := Data'First;
         begin
            for I in 1 .. Args.Get ("files").Length / 2 loop
               declare
                  Length : constant Natural := Args.Get ("files").Item (2 * I).Int;
               begin
                  Files.Include
                    (Args.Get ("files").Item (2 * I - 1).Str,
                     To_Unbounded_String (To_String (Data (Next .. Next + Length - 1))));
                  Next := Next + Length;
               end;
            end loop;
         end;
         Context := Create_Context
           (Charset => "utf-8", Unit_Provider => Create_Unit_Provider_Reference (Memory_Provider'(null record)));
      elsif Name = "set" then             --  { name } with its new contents: parsed again
         Files.Include (Args.Str ("name"), To_Unbounded_String (To_String (Data)));
         Result.Set ("errors", Errors_Of (Load (Args.Str ("name"), Again => True)));
      elsif Name = "parse" then           --  { names }
         for I in 1 .. Args.Get ("names").Length loop
            declare
               File : constant String := Args.Get ("names").Item (I).Str;
               Unit : constant Analysis_Unit := Load (File, Again => True);
            begin
               if Unit.Has_Diagnostics then
                  Result.Set (File, Errors_Of (Unit));
               end if;
            end;
         end loop;
      elsif Name = "resolve" then         --  { names, list }
         declare
            T : Totals;
         begin
            for I in 1 .. Args.Get ("names").Length loop
               declare
                  File : constant String := Args.Get ("names").Item (I).Str;
                  List : constant JSON.Value := (if Args.Bool ("list") then JSON.New_Array else JSON.Null_Value);
               begin
                  Resolve (Load (File), List, T);
                  if Args.Bool ("list") then
                     Result.Set (File, List);
                  end if;
               end;
            end loop;
            if not Args.Bool ("list") then
               Result.Set ("names", T.Names);
               Result.Set ("resolved", T.Resolved);
               Result.Set ("failed", T.Failed);
               Result.Set ("errors", T.Errors);
            end if;
         end;
      elsif Name in "references" | "declaration" then      --  { name, line, column, names }
         declare
            Unit : constant Analysis_Unit := Load (Args.Str ("name"));
            Node : constant Ada_Node := Unit.Root.Lookup
              ((Line_Number (Args.Int ("line")), Column_Number (Args.Int ("column"))));
            D    : constant Defining_Name := Declaration (Node.As_Name);
         begin
            Result.Set ("file", D.Unit.Get_Filename);
            Result.Set ("line", Integer (Start_Sloc (D.Sloc_Range).Line));
            if Name = "references" then
               declare
                  Names : constant JSON.Value := Args.Get ("names");
                  Units : Analysis_Unit_Array (1 .. Names.Length);
                  List  : constant JSON.Value := JSON.New_Array;
                  One   : JSON.Value;
               begin
                  for I in Units'Range loop
                     Units (I) := Load (Names.Item (I).Str);
                  end loop;
                  for R of D.P_Find_All_References (Units) loop
                     One := JSON.New_Array;
                     One.Append (JSON."+" (Ref (R).Unit.Get_Filename));
                     Add_Place (One, Ref (R));
                     List.Append (One);
                  end loop;
                  Result.Set ("references", List);
               end;
            end if;
         end;
      else
         raise Constraint_Error with "no call " & Name;
      end if;
      return Result;
   end Handle;

begin
   Handler := Handle'Access;
end Lal;
