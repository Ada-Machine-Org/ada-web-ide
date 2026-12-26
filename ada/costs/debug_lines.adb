--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Ordered_Maps;
with Interfaces;

package body Debug_Lines with SPARK_Mode => Off is

   use Program_Image, Interfaces;

   Damaged : exception;

   --  Numbers of the DWARF standard that matter here
   Tag_Inlined_Subroutine : constant := 16#1D#;
   Tag_Subprogram         : constant := 16#2E#;
   At_Name                : constant := 16#03#;
   At_Statements          : constant := 16#10#;
   At_Low_PC              : constant := 16#11#;
   At_Folder              : constant := 16#1B#;
   At_Abstract_Origin     : constant := 16#31#;
   At_File                : constant := 16#3A#;
   At_Line                : constant := 16#3B#;
   At_Specification       : constant := 16#47#;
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

   --  A copy as it is found; the entry it refers to, at offset Origin, may come later in the file.
   type Early_Copy is record
      Origin : Natural;
      Into   : Word;
   end record;
   package Early_Vectors is new Ada.Containers.Vectors (Positive, Early_Copy);
   package Name_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);

   --  .debug_info is a tree of entries for each unit. What attributes an entry has, and in what form, is in
   --  .debug_abbrev, under the number the entry starts with. Attributes have no length of their own, so each one has to
   --  be read to get to the next; that is why an unknown form ends it all.
   --  First all units are read into Items and Early, then these are turned into Entities and Copies, when every offset
   --  can be looked up.
   procedure Load is
      Info    : constant Section := Find (".debug_info");
      Abbrev  : constant Section := Find (".debug_abbrev");
      Strings : constant Section := Find (".debug_str");
      Table   : constant Section := Find (".debug_line");
      Items   : Item_Maps.Map;
      Early   : Early_Vectors.Vector;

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
      function Files (At_Offset : Natural; Home : String) return Name_Vectors.Vector is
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
                  Name   : constant String := Line_Text (P);
                  Folder : constant Natural := Count (P);
               begin
                  Skip (P);                                --  time
                  Skip (P);                                --  length
                  R.Append (To_Unbounded_String (Join ((if Folder in 1 .. Folders.Last_Index
                                                        then To_String (Folders (Folder)) else Home), Name)));
               end;
            end loop;
         end return;
      end Files;

      type Datum is record
         --  a number, an address, a file position of a text or an offset in .debug_info
         Value : Word := 0;

         Block : Boolean := False;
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
         return (0, True);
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
         Q, Code : Natural;
         No_Code : constant Word := Word'Last;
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
               Has_Statements : Boolean := False;
               D        : Datum;
               It       : Item;
               Folder   : Unbounded_String;
               Linkage  : Boolean := False;
            begin
               if Kind = 0 then
                  Around.Delete_Last;
               else
                  A := Kinds (Kind);
                  Tag := Count (A);
                  Children := Byte (A) /= 0;
                  loop
                     Name := Count (A);
                     Form := Count (A);
                     exit when Name = 0 and then Form = 0;
                     D := Read (P, Form, Address_Size, Unit);
                     if not D.Block then
                        case Name is
                           when At_Name =>
                              if Tag = Tag_Subprogram and then not Linkage then
                                 It.Name := To_Unbounded_String (Text (Natural (D.Value)));
                              end if;
                           when At_Linkage_Name | 16#2007# =>          --  or DW_AT_MIPS_linkage_name
                              It.Name := To_Unbounded_String (Text (Natural (D.Value)));
                              Linkage := True;
                           when At_Statements =>
                              Statements := Natural (D.Value);
                              Has_Statements := True;
                           when At_Folder => Folder := To_Unbounded_String (Text (Natural (D.Value)));
                           when At_File => File := Natural (D.Value);
                           when At_Line => It.Line := Natural (D.Value);
                           when At_Low_PC =>
                              It.Placed := True;
                              It.Address := D.Value;
                           when At_Abstract_Origin | At_Specification => It.Origin := Natural (D.Value);
                           when others => null;
                        end case;
                     end if;
                  end loop;
                  if Around.Is_Empty and then Has_Statements then          --  the unit itself
                     Known := Files (Statements, To_String (Folder));
                  end if;
                  if Tag = Tag_Subprogram then
                     if File in 1 .. Known.Last_Index then
                        It.File := Known (File);
                     end if;
                     Items.Include (Here, It);
                  elsif Tag = Tag_Inlined_Subroutine and then not Around.Is_Empty
                    and then Around.Last_Element /= No_Code then
                     Early.Append (Early_Copy'(It.Origin, Around.Last_Element));
                  end if;
                  if Children then
                     Around.Append (if Tag = Tag_Subprogram then (if It.Placed then It.Address else No_Code)
                                    elsif Around.Is_Empty then No_Code else Around.Last_Element);
                  end if;
                  exit when Around.Is_Empty;
               end if;
            end;
         end loop;
      end Read_Unit;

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
         begin
            if It.Origin > 0 and then Items.Contains (It.Origin) then
               Origin := Items (It.Origin);
            end if;
            if Length (Origin.Name) > 0 then
               Entities.Append (Entity'(Origin.Name, Origin.File, Origin.Line, It.Placed, It.Address, False));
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
   exception
      when Damaged =>                                       --  a form this does not know: do without
         Unload;
   end Load;

   procedure Unload is
   begin
      Entities.Clear;
      Copies.Clear;
   end Unload;

end Debug_Lines;
