--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Ordered_Maps;
with Interfaces;
with Long_Texts;

package body Debug_Lines with SPARK_Mode => Off is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Program_Image, Interfaces;

   Damaged : exception;

   --  Numbers of the DWARF standard that matter here
   Tag_Inlined_Subroutine : constant := 16#1D#;
   Tag_Subprogram         : constant := 16#2E#;
   Tag_Array              : constant := 16#01#;
   Tag_Member             : constant := 16#0D#;
   Tag_Structure          : constant := 16#13#;
   Tag_Typedef            : constant := 16#16#;
   Tag_Range              : constant := 16#21#;
   Tag_Variant            : constant := 16#19#;
   Tag_Variant_Part       : constant := 16#33#;
   Tag_Variable           : constant := 16#34#;
   Tag_Module             : constant := 16#1E#;
   Tag_Namespace          : constant := 16#39#;
   At_Location            : constant := 16#02#;
   At_Name                : constant := 16#03#;
   At_Statements          : constant := 16#10#;
   At_Low_PC              : constant := 16#11#;
   At_High_PC             : constant := 16#12#;
   At_Folder              : constant := 16#1B#;
   At_Abstract_Origin     : constant := 16#31#;
   At_Lower_Bound         : constant := 16#22#;
   At_Upper_Bound         : constant := 16#2F#;
   At_Member_Location     : constant := 16#38#;
   At_Type                : constant := 16#49#;
   At_File                : constant := 16#3A#;
   At_Line                : constant := 16#3B#;
   At_Specification       : constant := 16#47#;
   At_Ranges              : constant := 16#55#;
   At_Call_File           : constant := 16#58#;
   At_Call_Line           : constant := 16#59#;
   At_Linkage_Name        : constant := 16#6E#;

   --  An entry as it stands in the file; an entry may refer to another one for its name. Origin is the offset of that
   --  one in .debug_info, 0 if there is none.
   type Item is record
      Name, File          : Unbounded_String;
      Line, Origin        : Natural := 0;
      Placed, Has_Copies  : Boolean := False;
      Address             : Word := 0;
   end record;

   --  By offset
   package Item_Maps is new Ada.Containers.Ordered_Maps (Natural, Item);

   --  A variable, a type, or a part of one: component or range. Those are found through their Parent. All offsets are
   --  in .debug_info, 0 if there is none.
   type Shape is record
      Tag, Parent, Of_Type : Natural := 0;
      Name, File           : Unbounded_String;
      Line                 : Natural := 0;
      Lower                : Integer := 1;                  --  Ada's default, which is left out
      Upper                : Integer := 0;
      Bounded              : Boolean := False;              --  Upper is known
      Placed               : Boolean := False;
      Address              : Word := 0;                     --  of a component: from the start of the record
   end record;
   package Shape_Maps is new Ada.Containers.Ordered_Maps (Natural, Shape);
   --  A copy as it is found; the entry it refers to, at offset Origin, may come later in the file.
   type Early_Copy is record
      Origin : Natural;
      Into   : Word;
   end record;
   package Early_Vectors is new Ada.Containers.Vectors (Positive, Early_Copy);

   function "<" (A, B : Span) return Boolean is (A.First < B.First);
   package Span_Sorting is new Span_Vectors.Generic_Sorting;
   package Name_Maps is new Ada.Containers.Ordered_Maps (Unbounded_String, Positive);

   --  .debug_info is a tree of entries for each unit. What attributes an entry has, and in what form, is in
   --  .debug_abbrev, under the number the entry starts with. Attributes have no length of their own, so each one has to
   --  be read to get to the next; that is why an unknown form ends it all.
   --  First all units are read into Items and Early, then these are turned into Entities and Copies, when every offset
   --  can be looked up.
   procedure Load (Lines : Boolean := False) is
      Info    : constant Section := Find (".debug_info");
      Abbrev  : constant Section := Find (".debug_abbrev");
      Strings : constant Section := Find (".debug_str");
      Table   : constant Section := Find (".debug_line");
      Ranges  : constant Section := Find (".debug_ranges");
      Items   : Item_Maps.Map;
      Early   : Early_Vectors.Vector;
      Shapes  : Shape_Maps.Map;
      Numbers : Name_Maps.Map;                              --  of Debug_Lines.Files

      --  In the functions from here to Line_Text, P is a position in the file and moves on.
      function Byte (P : in out Natural) return Natural is
      begin
         P := P + 1;
         return U8 (P - 1);
      end Byte;
      function Word_16 (P : in out Natural) return Natural is
      begin
         P := P + 2;
         return U16 (P - 2);
      end Word_16;
      function Word_32 (P : in out Natural) return Word is
      begin
         P := P + 4;
         return U32 (P - 4);
      end Word_32;

      --  LEB128; bits beyond 32 are dropped, no number of interest has them
      function Number (P : in out Natural) return Word is
         R     : Word := 0;
         Shift : Natural := 0;
         B     : Natural;
      begin
         loop
            B := Byte (P);
            if Shift < 32 then
               R := R or Shift_Left (Word (B mod 128), Shift);
            end if;
            Shift := Shift + 7;
            exit when B < 128;
         end loop;
         return R;
      end Number;

      function Count (P : in out Natural) return Natural is (Natural (Number (P)));
      procedure Skip (P : in out Natural) is
         Ignored : constant Word := Number (P) with Unreferenced;
      begin
         null;
      end Skip;
      function Line_Text (P : in out Natural) return String is
         S : constant String := Text (P);
      begin
         P := P + S'Length + 1;
         return S;
      end Line_Text;

      --  Names of the files of a unit, with folders, from the header of its line number table at At_Offset in
      --  .debug_line. Home is the folder of the compilation. Empty for a table in another version.
      function Files_Of (At_Offset : Natural; Home : String) return Name_Vectors.Vector is
         P       : Natural := Table.Offset + At_Offset;
         Lengths : Natural;
         Folders : Name_Vectors.Vector;
         function Join (Folder, Name : String) return String is
           (if Name'Length > 0 and then Name (Name'First) = '/' then Name
            elsif Folder'Length = 0 or else Folder (Folder'Last) = '/' then Folder & Name else Folder & "/" & Name);
      begin
         return R : Name_Vectors.Vector do
            P := P + 4;
            if Word_16 (P) not in 2 .. 4 then
               return;
            end if;
            P := P + 4;                                     --  length of this header

            --  four fields of one byte; since version 4 there is a fifth, maximum_operations_per_instruction
            P := P + (if U16 (Table.Offset + At_Offset + 4) >= 4 then 5 else 4);
            Lengths := Byte (P);                            --  of the standard opcodes
            P := P + Lengths - 1;
            while U8 (P) /= 0 loop
               Folders.Append (To_Unbounded_String (Join (Home, Line_Text (P))));
            end loop;
            P := P + 1;
            while U8 (P) /= 0 loop
               declare
                  Name   : constant Unbounded_String := To_Unbounded_String (Line_Text (P));
                  Folder : constant Natural := Count (P);
               begin
                  Skip (P);                                --  time
                  Skip (P);                                --  length
                  R.Append (To_Unbounded_String (Join ((if Folder in 1 .. Folders.Last_Index
                                                        then To_String (Folders (Folder)) else Home), To_String (Name))));
               end;
            end loop;
         end return;
      end Files_Of;

      --  The index of a file name in Files, where it is put if it is new
      function File_Number (Known : Name_Vectors.Vector; File : Natural) return Natural is
      begin
         if File not in 1 .. Known.Last_Index then
            return 0;
         elsif not Numbers.Contains (Known (File)) then
            Files.Append (Known (File));
            Numbers.Include (Known (File), Files.Last_Index);
         end if;
         return Numbers (Known (File));
      end File_Number;

      --  Fills Spans from the line number program behind the header at At_Offset. The program is run as the standard
      --  describes it; each row it makes holds up to the next one of the sequence.
      procedure Read_Lines (At_Offset : Natural; Known : Name_Vectors.Vector) is
         P       : Natural := Table.Offset + At_Offset;
         Last    : constant Natural := P + 4 + Natural (U32 (P));
         Version : constant Natural := U16 (P + 4);
         Lengths : Natural;                                 --  where those of the standard opcodes are
         Step, Base, Width, First_Special, Code, Next : Natural;
         Address : Word := 0;
         File    : Natural := 1;
         Line    : Integer := 1;
         Open    : Boolean := False;                        --  there is a row before this one
         Row     : Span;

         procedure Add_Row is
         begin
            if Open and then Address > Row.First then
               Row.Next := Address;
               Spans.Append (Row);
            end if;
            if not Open or else Address > Row.First or else Line > 0 then
               Row := (Address, Address, File_Number (Known, File), Integer'Max (0, Line));
            end if;
            Open := True;
         end Add_Row;

         function Signed (B : Natural) return Integer is (if B > 127 then B - 256 else B);

         function Signed_Number return Integer is
            R     : Word := 0;
            Shift : Natural := 0;
            B     : Natural;
         begin
            loop
               B := Byte (P);
               if Shift < 32 then
                  R := R or Shift_Left (Word (B mod 128), Shift);
               end if;
               Shift := Shift + 7;
               exit when B < 128;
            end loop;
            if B >= 64 and then Shift < 32 then
               R := R or Shift_Left (Word'Last, Shift);
            end if;
            return (if R < 2 ** 31 then Integer (R) else -Integer (not R) - 1);
         end Signed_Number;
      begin
         if Version not in 2 .. 4 then
            return;
         end if;
         Next := P + 10 + Natural (U32 (P + 6));            --  the program
         P := P + 10;
         Step := Byte (P);
         P := P + (if Version >= 4 then 2 else 1);          --  operations per instruction; default_is_stmt
         Base := Byte (P);
         Width := Byte (P);
         First_Special := Byte (P);
         Lengths := P;
         P := Next;
         while P < Last loop
            Code := Byte (P);
            if Code >= First_Special then
               Address := Address + Word (Step * ((Code - First_Special) / Width));
               Line := Line + Signed (Base) + (Code - First_Special) mod Width;
               Add_Row;
            else
               case Code is
                  when 0 =>
                     Next := Count (P);
                     Next := P + Next;
                     case Byte (P) is
                        when 1 =>                           --  end of a sequence
                           Line := 0;
                           Add_Row;
                           Open := False;
                           Address := 0;
                           File := 1;
                           Line := 1;
                        when 2      => Address := (if Next - P = 2 then Word (U16 (P)) else U32 (P));
                        when others => null;
                     end case;
                     P := Next;
                  when 1 => Add_Row;
                  when 2 => Address := Address + Word (Step) * Number (P);
                  when 3 => Line := Line + Signed_Number;
                  when 4 => File := Count (P);
                  when 8 => Address := Address + Word (Step * ((255 - First_Special) / Width));
                  when 9 => Address := Address + Word (Word_16 (P));
                  when others =>
                     for I in 1 .. U8 (Lengths + Code - 1) loop
                        Skip (P);
                     end loop;
               end case;
            end if;
         end loop;
      end Read_Lines;

      type Datum is record
         --  a number, an address, a file position of a text or an offset in .debug_info
         Value : Word := 0;

         Block : Boolean := False;                          --  several bytes, from file position Value on
      end record;

      --  Reads one attribute and moves on. Unit is the unit's offset in .debug_info, to which most references are
      --  relative.
      function Read (P : in out Natural; Form, Address_Size, Unit : Natural) return Datum is
         N : Natural;
         function Just (Value : Word) return Datum is ((Value, False));
      begin
         case Form is
            when 16#01# =>                                                              --  addr
               P := P + Address_Size;
               return Just ((if Address_Size = 2 then Word (U16 (P - 2)) else U32 (P - 4)));
            when 16#0B# | 16#0C# => return Just (Word (Byte (P)));  --  data1, flag
            when 16#05# => return Just (Word (Word_16 (P)));
            when 16#06# | 16#17# => return Just (Word_32 (P));  --  data4, sec_offset
            when 16#07# | 16#20# =>                                                     --  data8, ref_sig8
               P := P + 8;
               return Just (U32 (P - 8));
            when 16#08# =>                                                              --  string
               N := P;
               P := P + Text (P)'Length + 1;
               return Just (Word (N));
            when 16#0E# => return Just (Word (Strings.Offset) + Word_32 (P));  --  strp
            when 16#0D# | 16#0F# => return Just (Number (P));  --  sdata, udata
            when 16#10# => return Just (Word_32 (P));  --  ref_addr

            --  References within the unit
            when 16#11# => return Just (Word (Unit) + Word (Byte (P)));
            when 16#12# => return Just (Word (Unit) + Word (Word_16 (P)));
            when 16#13# => return Just (Word (Unit) + Word_32 (P));
            when 16#15# => return Just (Word (Unit) + Number (P));

            when 16#19# => return Just (1);  --  flag_present

            --  Blocks
            when 16#0A# => N := Byte (P);
            when 16#03# => N := Word_16 (P);
            when 16#04# => N := Natural (Word_32 (P));
            when 16#09# | 16#18# => N := Count (P);

            when others => raise Damaged;
         end case;
         P := P + N;
         return (Word (P - N), True);
      end Read;

      --  Entries of one unit, one after the other. Around has the address of the subprogram with code around the
      --  present entry for each level of the tree, or No_Code: a copy belongs to the innermost one.
      --  Unit is the unit's offset in .debug_info, First and Last limit its entries in the file, Codes is the offset of
      --  its abbreviations in .debug_abbrev.
      procedure Read_Unit (Unit, First, Last, Codes, Address_Size : Natural) is
         package Offsets is new Ada.Containers.Ordered_Maps (Natural, Natural);
         Kinds   : Offsets.Map;                             --  number of an abbreviation -> its place in the file
         Known   : Name_Vectors.Vector;                     --  the files
         P       : Natural := First;
         package Holders is new Ada.Containers.Vectors (Positive, Word);
         Around  : Holders.Vector;                          --  one for each level
         Parents : Holders.Vector;                          --  the same: the entry they belong to
         Scopes  : Name_Vectors.Vector;                     --  the same: what goes before the names in them, "a__b__"
         Q, Code : Natural;
         No_Code : constant Word := Word'Last;
         Start   : Word := 0;                               --  of the unit's code

         --  Pieces of an inlined copy, from the attributes of its entry. What is an offset in .debug_info for now.
         procedure Add_Pieces (It : Item; High : Word; High_Is_Size : Boolean; At_Ranges, File, Line : Natural) is
            P    : Natural;
            A, B : Word;
            One  : Piece := (It.Origin, 0, 0, File_Number (Known, File), Line, Natural (Around.Length));
            Home : Word := Start;

            procedure Add (First, Next : Word) is
            begin
               if Next > First then
                  One.First := First;
                  One.Next := Next;
                  Pieces.Append (One);
               end if;
            end Add;
         begin
            if It.Placed then
               Add (It.Address, (if High_Is_Size then It.Address + High else High));
            elsif At_Ranges < Ranges.Size then
               P := Ranges.Offset + At_Ranges;
               loop
                  if Address_Size = 2 then
                     A := Word (Word_16 (P));
                     B := Word (Word_16 (P));
                  else
                     A := Word_32 (P);
                     B := Word_32 (P);
                  end if;
                  exit when A = 0 and then B = 0;
                  if A = (if Address_Size = 2 then 16#FFFF# else Word'Last) then
                     Home := B;
                  else
                     Add (Home + A, Home + B);
                  end if;
               end loop;
            end if;
         end Add_Pieces;
      begin
         Q := Abbrev.Offset + Codes;
         loop
            Code := Count (Q);
            exit when Code = 0;
            Kinds.Include (Code, Q);
            Skip (Q);                                       --  tag
            Q := Q + 1;                                     --  children
            loop
               Code := Count (Q);
               exit when Count (Q) = 0 and then Code = 0;
            end loop;
         end loop;
         while P < Last loop
            declare
               Here     : constant Natural := P - Info.Offset;
               Kind     : constant Natural := Count (P);
               A, Tag   : Natural;
               Children : Boolean;
               Name, Form, Statements, File : Natural := 0;
               Call_File, Call_Line : Natural := 0;
               At_Range : Natural := Natural'Last;
               High     : Word := 0;
               Is_Size  : Boolean := False;                 --  High is
               Has_Statements : Boolean := False;
               D        : Datum;
               It       : Item;
               Folder   : Unbounded_String;
               Linkage  : Boolean := False;
               Simple   : Unbounded_String;                 --  the name within its scope
               Form_Of  : Shape;
            begin
               if Kind = 0 then
                  Around.Delete_Last;
                  Parents.Delete_Last;
                  Scopes.Delete_Last;
               else
                  A := Kinds (Kind);
                  Tag := Count (A);
                  Children := Byte (A) /= 0;
                  loop
                     Name := Count (A);
                     Form := Count (A);
                     exit when Name = 0 and then Form = 0;
                     D := Read (P, Form, Address_Size, Unit);
                     if D.Block then
                        --  DW_OP_addr: a variable at a fixed place
                        if Name = At_Location and then Address_Size = 4 and then U8 (Natural (D.Value)) = 3 then
                           Form_Of.Placed := True;
                           Form_Of.Address := U32 (Natural (D.Value) + 1);
                        end if;
                     else
                        case Name is
                           when At_Name =>
                              if Tag in Tag_Subprogram | Tag_Variable | Tag_Member | Tag_Module | Tag_Namespace then
                                 Simple := To_Unbounded_String (Text (Natural (D.Value)));
                              end if;
                           when At_Linkage_Name | 16#2007# =>          --  or DW_AT_MIPS_linkage_name
                              It.Name := To_Unbounded_String (Text (Natural (D.Value)));
                              Linkage := True;
                           when At_Statements =>
                              Statements := Natural (D.Value);
                              Has_Statements := True;
                           when At_Folder => Folder := To_Unbounded_String (Text (Natural (D.Value)));
                           when At_Type => Form_Of.Of_Type := Natural (D.Value);
                           when At_Member_Location => Form_Of.Address := D.Value;
                           when At_Lower_Bound =>
                              Form_Of.Lower := (if D.Value < 2 ** 31 then Integer (D.Value) else -Integer (not D.Value) - 1);
                           when At_Upper_Bound =>
                              if D.Value < 2 ** 31 and then Form not in 16#10# .. 16#15# then      --  not a reference
                                 Form_Of.Upper := Integer (D.Value);
                                 Form_Of.Bounded := True;
                              end if;
                           when At_File => File := Natural (D.Value);
                           when At_Line => It.Line := Natural (D.Value);
                           when At_Low_PC =>
                              It.Placed := True;
                              It.Address := D.Value;
                           when At_High_PC =>
                              High := D.Value;
                              Is_Size := Form /= 16#01#;
                           when At_Ranges => At_Range := Natural (D.Value);
                           when At_Call_File => Call_File := Natural (D.Value);
                           when At_Call_Line => Call_Line := Natural (D.Value);
                           when At_Abstract_Origin | At_Specification => It.Origin := Natural (D.Value);
                           when others => null;
                        end case;
                     end if;
                  end loop;
                  --  GNAT-LLVM gives the name of the symbol only where it cannot be told from the scopes: packages are
                  --  modules, and an entry in one has its simple name.
                  if not Linkage then
                     It.Name := (if Tag /= Tag_Member and then Length (Simple) > 0 and then not Scopes.Is_Empty
                                 then Scopes.Last_Element & Simple else Simple);
                  end if;
                  if Around.Is_Empty and then Has_Statements then          --  the unit itself
                     Known := Files_Of (Statements, To_String (Folder));
                     Start := It.Address;
                     if Lines then
                        Read_Lines (Statements, Known);
                     end if;
                  end if;
                  if Tag = Tag_Subprogram then
                     if File in 1 .. Known.Last_Index then
                        It.File := Known (File);
                     end if;
                     Items.Include (Here, It);
                  elsif Tag in Tag_Array | Tag_Member | Tag_Structure | Tag_Typedef | Tag_Range | Tag_Variable
                    | Tag_Variant | Tag_Variant_Part
                  then
                     Form_Of.Tag := Tag;
                     Form_Of.Name := It.Name;
                     Form_Of.Line := It.Line;
                     Form_Of.Parent := (if Parents.Is_Empty then 0 else Natural (Parents.Last_Element));
                     if File in 1 .. Known.Last_Index then
                        Form_Of.File := Known (File);
                     end if;
                     Shapes.Include (Here, Form_Of);
                  elsif Tag = Tag_Inlined_Subroutine and then not Around.Is_Empty
                    and then Around.Last_Element /= No_Code then
                     Early.Append (Early_Copy'(It.Origin, Around.Last_Element));
                     if Lines then
                        Add_Pieces (It, High, Is_Size, At_Range, Call_File, Call_Line);
                     end if;
                  end if;
                  if Children then
                     Parents.Append (Word (Here));
                     Scopes.Append (if Tag in Tag_Subprogram | Tag_Module | Tag_Namespace and then Length (Simple) > 0
                                    then (if Scopes.Is_Empty then Simple else Scopes.Last_Element & Simple) & "__"
                                    elsif Scopes.Is_Empty then Null_Unbounded_String else Scopes.Last_Element);
                     Around.Append (if Tag = Tag_Subprogram then (if It.Placed then It.Address else No_Code)
                                    elsif Around.Is_Empty then No_Code else Around.Last_Element);
                  end if;
                  exit when Around.Is_Empty;
               end if;
            end;
         end loop;
      end Read_Unit;

      --  Looks for tasks in a variable or component of the type at offset Of_Type. Path, Address and Count are what led
      --  there. A task is a record with a component _stack.
      procedure Look (Of_Type : Natural; Path : String; Address : Word; Count : Positive; Level : Natural := 0) is
         Number : Integer := 1;

         --  How many elements the array has, 0 if that is not known. Its ranges follow it.
         function Elements (At_Array : Natural) return Integer is
            Most   : constant := 2 ** 24;                   --  more bytes than any memory here
            Result : Integer := 1;
            Any    : Boolean := False;
            C      : Shape_Maps.Cursor := Shapes.Ceiling (At_Array + 1);
         begin
            while Shape_Maps.Has_Element (C) and then Shapes (C).Parent = At_Array loop
               if Shapes (C).Tag = Tag_Range then
                  Any := True;
                  if not Shapes (C).Bounded or else Shapes (C).Lower not in -Most .. Most
                    or else Shapes (C).Upper not in Shapes (C).Lower .. Most
                    or else Result > Most / (Shapes (C).Upper - Shapes (C).Lower + 1) then
                     return 0;
                  end if;
                  Result := Result * (Shapes (C).Upper - Shapes (C).Lower + 1);
               end if;
               Shape_Maps.Next (C);
            end loop;
            return (if Any then Result else 0);
         end Elements;

         --  Whether the component M belongs to the record at Of_Type, also in a variant of it
         function Is_Part (M : Shape) return Boolean is
           (M.Parent = Of_Type
            or else (Shapes.Contains (M.Parent) and then Shapes (M.Parent).Tag in Tag_Variant | Tag_Variant_Part
                     and then Is_Part (Shapes (M.Parent))));

         C : Shape_Maps.Cursor;
      begin
         if Level > 8 or else not Shapes.Contains (Of_Type) then
            return;
         end if;
         case Shapes (Of_Type).Tag is
            when Tag_Typedef => Look (Shapes (Of_Type).Of_Type, Path, Address, Count, Level + 1);
            when Tag_Array =>
               Number := Elements (Of_Type);
               if Number in 1 .. 1000 and then Count <= 1000 then
                  Look (Shapes (Of_Type).Of_Type, Path, Address, Count * Number, Level + 1);
               end if;
            when Tag_Structure =>
               --  The components follow their record; types may stand between them.
               C := Shapes.Ceiling (Of_Type + 1);
               while Shape_Maps.Has_Element (C) and then Shapes (C).Parent >= Of_Type loop
                  if Shapes (C).Tag = Tag_Member and then Is_Part (Shapes (C)) then
                     if To_String (Shapes (C).Name) = "_stack" then
                        if Shapes.Contains (Shapes (C).Of_Type) and then Shapes (Shapes (C).Of_Type).Tag = Tag_Array then
                           Number := Elements (Shapes (C).Of_Type);
                           if Number > 0 then
                              --  The place of the component is that of the task type. The record of a task with
                              --  discriminants is a subtype and has the place of the variable.
                              Stacks.Append (Task_Stack'(To_Unbounded_String (Path), Shapes (C).File,
                                                         Shapes (C).Line, Count, Number,
                                                         Address + Shapes (C).Address));
                           end if;
                        end if;
                     elsif To_String (Shapes (C).Name) = "_parent" then            --  what a tagged type inherits
                        Look (Shapes (C).Of_Type, Path, Address + Shapes (C).Address, Count, Level + 1);
                     elsif Length (Shapes (C).Name) > 0 and then Element (Shapes (C).Name, 1) /= '_' then
                        Look (Shapes (C).Of_Type, Path & "." & To_String (Shapes (C).Name),
                              Address + Shapes (C).Address, Count, Level + 1);
                     end if;
                  end if;
                  Shape_Maps.Next (C);
               end loop;
            when others => null;
         end case;
      end Look;

      package Indices is new Ada.Containers.Ordered_Maps (Natural, Positive);
      Index : Indices.Map;
      P     : Natural := Info.Offset;
   begin
      Unload;
      while P + 11 <= Info.Offset + Info.Size loop
         declare
            Unit    : constant Natural := P;
            Length  : constant Natural := Natural (Word_32 (P));
            Version : constant Natural := Word_16 (P);
            Codes   : Natural;
            Size    : Natural;
         begin
            if Version in 2 .. 4 then
               Codes := Natural (Word_32 (P));
               Size := Byte (P);
               Read_Unit (Unit - Info.Offset, P, Unit + 4 + Length, Codes, Size);
            end if;
            P := Unit + 4 + Length;
         end;
      end loop;

      --  An entry with an origin only adds to it: the code, or nothing.
      for C in Items.Iterate loop
         declare
            It     : constant Item := Items (C);
            Origin : Item := It;
            Symbol : Integer;
         begin
            if It.Origin > 0 and then Items.Contains (It.Origin) then
               Origin := Items (It.Origin);
            end if;
            if Length (Origin.Name) > 0 then
               --  The symbol table has the exact name, with the number of an overloaded one, if there is code.
               Symbol := (if It.Placed
                          then Starting (if Processor = Thumb then It.Address and not 1 else It.Address) else None);
               Entities.Append
                 (Entity'((if Symbol = None then Origin.Name else Subprograms (Symbol).Name),
                          Origin.File, Origin.Line, It.Placed, It.Address, False));
               Index.Include (Item_Maps.Key (C), Entities.Last_Index);
            end if;
         end;
      end loop;
      for C of Early loop
         if Index.Contains (C.Origin) then
            Entities (Index (C.Origin)).Inlined := True;
            if not (for some X of Copies => X.What = Index (C.Origin) and then X.Into = C.Into) then
               Copies.Append (Copy'(Index (C.Origin), C.Into));
            end if;
         end if;
      end loop;
      for X of Pieces loop
         X.What := (if Index.Contains (X.What) then Index (X.What) else 0);
      end loop;
      Span_Sorting.Sort (Spans);
      for C in Shapes.Iterate loop
         if Shapes (C).Tag = Tag_Variable and then Shapes (C).Placed and then Shapes (C).Address > 0 then
            if Lines and then Length (Shapes (C).File) > 0 then
               Variables.Append (Variable'(Shapes (C).Address, File_Number ([Shapes (C).File], 1), Shapes (C).Line));
            end if;
            Look (Shapes (C).Of_Type, To_String (Shapes (C).Name), Shapes (C).Address, 1);
         end if;
      end loop;
   exception
      when Damaged =>                                       --  a form this does not know: do without
         Unload;
   end Load;

   procedure Unload is
   begin
      Entities.Clear;
      Copies.Clear;
      Stacks.Clear;
      Files.Clear;
      Spans.Clear;
      Pieces.Clear;
      Variables.Clear;
   end Unload;

end Debug_Lines;
