--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Fixed;
with Ada.Unchecked_Deallocation;

package body Program_Image with SPARK_Mode => Off is

   use Ada.Strings.Fixed, Bridge, Interfaces;

   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);
   File : Bytes_Access;
   Kind : Processors;

   type Part is record
      Name, Offset, Size, Link : Natural := 0;
      Category, Flags, Address : Word := 0;
   end record;
   package Part_Vectors is new Ada.Containers.Vectors (Natural, Part);
   Parts  : Part_Vectors.Vector;
   Listed : Integer := -1;                                  --  the last subprogram from the symbol table
   Names  : Natural := 0;                                   --  offset of the section names

   Program_Data : constant Word := 1;                       --  SHT_PROGBITS
   Symbol_Table : constant Word := 2;                       --  SHT_SYMTAB
   Executable   : constant Word := 4;                       --  SHF_EXECINSTR
   Loaded       : constant Word := 2;                       --  SHF_ALLOC

   --  The symbols $t (ARM) or $x (RISC-V) and $d mark where code and data begin.
   type Mark is record
      Address : Word;
      Data    : Boolean;
   end record;

   --  At one address data comes last, so it is what counts there.
   function "<" (A, B : Mark) return Boolean
     is (A.Address < B.Address or else (A.Address = B.Address and then A.Data < B.Data));

   package Mark_Vectors is new Ada.Containers.Vectors (Natural, Mark);
   package Mark_Sorting is new Mark_Vectors.Generic_Sorting;
   Marks : Mark_Vectors.Vector;                             --  sorted; each holds up to the next one

   function "<" (A, B : Subprogram) return Boolean is (A.Address < B.Address);
   package Subprogram_Sorting is new Subprogram_Vectors.Generic_Sorting;

   function U8 (At_Offset : Natural) return Natural is (Natural (File (At_Offset + 1)));
   function U16 (At_Offset : Natural) return Natural is (U8 (At_Offset) + 256 * U8 (At_Offset + 1));
   function U32 (At_Offset : Natural) return Word is (Word (U16 (At_Offset)) + 65536 * Word (U16 (At_Offset + 2)));

   function Text (At_Offset : Natural) return String is
      Last : Natural := At_Offset;
   begin
      while U8 (Last) /= 0 loop
         Last := Last + 1;
      end loop;
      return S : String (1 .. Last - At_Offset) do
         for I in S'Range loop
            S (I) := Character'Val (U8 (At_Offset + I - 1));
         end loop;
      end return;
   end Text;

   function Processor return Processors is (Kind);

   function Find (Name : String) return Section is
   begin
      for P of Parts loop
         if P.Category = Program_Data and then Text (Names + P.Name) = Name then
            return (P.Offset, P.Size);
         end if;
      end loop;
      return (0, 0);
   end Find;

   function Holds_Code (P : Part) return Boolean is (P.Category = Program_Data and then (P.Flags and Executable) /= 0
                                                     and then P.Size > 0);

   function Code_First return Word is
      R : Word := Word'Last;
   begin
      for P of Parts loop
         if Holds_Code (P) then
            R := Word'Min (R, P.Address);
         end if;
      end loop;
      return R;
   end Code_First;

   function Code_Last return Word is
      R : Word := 0;
   begin
      for P of Parts loop
         if Holds_Code (P) then
            R := Word'Max (R, P.Address + Word (P.Size) - 1);
         end if;
      end loop;
      return R;
   end Code_Last;

   --  File offset of a stretch of code, or 0
   function Place (Address : Word; Length : Natural) return Natural is
   begin
      for P of Parts loop
         if Holds_Code (P) and then Address >= P.Address and then Address - P.Address <= Word (P.Size)
           and then Natural (Address - P.Address) + Length <= P.Size then
            return P.Offset + Natural (Address - P.Address);
         end if;
      end loop;
      return 0;
   end Place;

   --  Without any mark before it, all in a section with code counts as code.
   function Is_Code (Address : Word) return Boolean is
      Low, Mid : Integer := 0;
      High     : Integer := Marks.Last_Index;
   begin
      if (Address and 1) /= 0 or else Place (Address, 2) = 0 then
         return False;
      end if;
      while Low <= High loop                                --  the last mark at or before the address
         Mid := (Low + High) / 2;
         if Marks (Mid).Address <= Address then
            Low := Mid + 1;
         else
            High := Mid - 1;
         end if;
      end loop;
      return High < 0 or else not Marks (High).Data;
   end Is_Code;

   function Code (Address : Word) return Half is (Half (U16 (Place (Address, 2))));

   function Constant_At (Address : Word; Value : out Word) return Boolean is
      Offset : constant Natural := Place (Address, 4);
   begin
      Value := (if Offset > 0 then U32 (Offset) else 0);
      return Offset > 0;
   end Constant_At;

   function Word_At (Address : Word; Value : out Word) return Boolean is
   begin
      Value := 0;
      for P of Parts loop
         if P.Category = Program_Data and then (P.Flags and Loaded) /= 0 and then P.Size >= 4 and then Address >= P.Address
           and then Address - P.Address <= Word (P.Size) - 4 then
            Value := U32 (P.Offset + Natural (Address - P.Address));
            return True;
         end if;
      end loop;
      return False;
   end Word_At;

   function Holder (Address : Word) return Integer is
      Low, Mid : Integer := 0;
      High     : Integer := Listed;
   begin
      while Low <= High loop
         Mid := (Low + High) / 2;
         if Subprograms (Mid).Address <= Address then
            Low := Mid + 1;
         else
            High := Mid - 1;
         end if;
      end loop;
      return High;
   end Holder;

   function Starting (Address : Word) return Integer is
      H : constant Integer := Holder (Address);
   begin
      return (if H /= None and then Subprograms (H).Address = Address then H else None);
   end Starting;

   function Entry_At (Address : Word) return Integer is
      H : constant Integer := Holder (Address);
   begin
      if H = None or else Subprograms (H).Address = Address then
         return H;
      end if;
      for I in Listed + 1 .. Subprograms.Last_Index loop
         if Subprograms (I).Address = Address then
            return I;
         end if;
      end loop;
      declare
         S : constant Subprogram := Subprograms (H);
      begin
         Subprograms.Append (Subprogram'(S.Name & "+" & Trim (Natural'Image (Natural (Address - S.Address)),
                                                              Ada.Strings.Left),
                                         Address, Integer'Max (0, S.Size - Natural (Address - S.Address)), S.Sized));
      end;
      return Subprograms.Last_Index;
   end Entry_At;

   function Object_At (Address : Word) return Integer is
      Low, Mid : Integer := 0;
      High     : Integer := Objects.Last_Index;
   begin
      while Low <= High loop
         Mid := (Low + High) / 2;
         if Objects (Mid).Address <= Address then
            Low := Mid + 1;
         else
            High := Mid - 1;
         end if;
      end loop;
      return (if High >= 0 and then Address - Objects (High).Address < Word (Integer'Max (1, Objects (High).Size))
              then High else None);
   end Object_At;

   --  Fills Marks, Objects and Subprograms from the symbol table, whose entries have 16 bytes: name, value, size (4
   --  bytes each), type and binding, visibility (1 each), section (2). The first entry is empty.
   procedure Read_Symbols (Table : Part) is
      Strings : constant Natural := Parts (Table.Link).Offset;
      Found   : Subprogram_Vectors.Vector;

      --  Assembler files give no type to some of their subprograms, and leave local labels behind.
      --  Category 2 is STT_FUNC, 0 is STT_NOTYPE; Binding 0 is STB_LOCAL.
      function Is_Subprogram (Name : String; Category, Binding, Size : Natural) return Boolean is
        (Category = 2
         or else (Category = 0 and then Name'Length > 0 and then Name (Name'First) in 'a' .. 'z' | 'A' .. 'Z' | '_'
               and then (Binding > 0 or else Size > 0)));

      --  $t, $x and $d, also with a number like $d.3; after $x there may be the instruction set, as in $xrv32i2p1_m2p0.
      function Is_Mark (Name : String) return Boolean is
        (Name'Length >= 2 and then Name (Name'First) = '$'
         and then (if Kind = RISC_V and then Name (Name'First + 1) = 'x' then True
                   else Name (Name'First + 1) in 't' | 'x' | 'd'
                        and then (Name'Length = 2 or else Name (Name'First + 2) = '.')));
   begin
      for I in 1 .. Table.Size / 16 - 1 loop
         declare
            At_Symbol : constant Natural := Table.Offset + 16 * I;
            Name      : constant String := Text (Strings + Natural (U32 (At_Symbol)));
            Value     : constant Word := U32 (At_Symbol + 4);
            Size      : constant Natural := Natural (U32 (At_Symbol + 8));
            Info      : constant Natural := U8 (At_Symbol + 12);
            Home      : constant Natural := U16 (At_Symbol + 14);
            Address   : constant Word := (if Kind = Thumb and then Info mod 16 = 2 then Value and not 1 else Value);
         begin
            if Home = 0 or else Home > Parts.Last_Index then
               null;
            elsif Info mod 16 = 1 and then (Parts (Home).Flags and Loaded) /= 0 then          --  STT_OBJECT
               Objects.Append (Subprogram'(To_Unbounded_String (Name), Address, Size, True));

               --  Data between code, such as the interrupt vectors, has no mark if it stands first in its section. There are
               --  no marks at all on AVR. A table of the compiler's library has no size there: it ends at the next symbol.
               if Holds_Code (Parts (Home)) then
                  Marks.Append (Mark'(Address, True));
                  if Kind = AVR and then Size > 0 then
                     Marks.Append (Mark'(Address + Word (Size), False));
                  end if;
               end if;
            elsif not Holds_Code (Parts (Home)) then
               null;
            elsif Is_Mark (Name) then
               Marks.Append (Mark'(Address, Name (2) = 'd'));
            else
               if Kind = AVR and then Info mod 16 in 0 | 2 then
                  Marks.Append (Mark'(Address, False));
               end if;
               if Is_Subprogram (Name, Info mod 16, Info / 16, Size) and then Place (Address, 2) > 0 then
                  Found.Append (Subprogram'(To_Unbounded_String (Name), Address, Size, Size > 0));
               end if;
            end if;
         end;
      end loop;
      Mark_Sorting.Sort (Marks);
      Subprogram_Sorting.Sort (Found);
      Subprogram_Sorting.Sort (Objects);
      for S of Found loop
         if Subprograms.Is_Empty or else Subprograms.Last_Element.Address /= S.Address then
            Subprograms.Append (S);
         elsif S.Size > Subprograms.Last_Element.Size then  --  two names of one subprogram: the one with a size
            Subprograms.Replace_Element (Subprograms.Last_Index, S);
         end if;
      end loop;
      Listed := Subprograms.Last_Index;
   end Read_Symbols;

   procedure Load (Data : Bytes) is
      Table, Each, Count : Natural;
   begin
      Unload;
      File := new Bytes'(1 .. Data'Length => 0);
      File.all := Data;

      --  The header has 52 bytes. In it: magic number at 0, class at 4 (1: 32 bits), byte order at 5 (1:
      --  little-endian), e_machine at 18, e_shoff at 32, e_shentsize at 46, e_shnum at 48, e_shstrndx at 50.
      if Data'Length < 52 or else U32 (0) /= 16#464C_457F# or else U8 (4) /= 1 or else U8 (5) /= 1 then
         raise Not_Supported with "this is not a 32-bit little-endian ELF file";
      end if;
      case U16 (18) is
         when 40     => Kind := Thumb;                      --  EM_ARM
         when 83     => Kind := AVR;                        --  EM_AVR
         when 243    => Kind := RISC_V;                     --  EM_RISCV
         when others => raise Not_Supported with "this processor is not supported";
      end case;
      Table := Natural (U32 (32));
      Each := U16 (46);
      Count := U16 (48);
      for I in 0 .. Count - 1 loop
         declare
            P : constant Natural := Table + I * Each;
         begin
            Parts.Append (Part'(Name => Natural (U32 (P)), Category => U32 (P + 4), Flags => U32 (P + 8),
                                Address => U32 (P + 12), Offset => Natural (U32 (P + 16)),
                                Size => Natural (U32 (P + 20)), Link => Natural (U32 (P + 24))));
         end;
      end loop;
      Names := Parts (U16 (50)).Offset;
      for P of Parts loop
         if P.Category = Symbol_Table then
            Read_Symbols (P);
         end if;
      end loop;

      --  A subprogram without a size goes up to the next one, or to the first data.
      for I in Subprograms.First_Index .. Subprograms.Last_Index loop
         if not Subprograms (I).Sized then
            declare
               Address : constant Word := Subprograms (I).Address;
               Next    : Word := (if I < Subprograms.Last_Index then Subprograms (I + 1).Address else Code_Last + 1);
               A       : Word := Address;
            begin
               --  RISC-V: two zero bytes are no instruction, but what fills the space up to an aligned address.
               while A < Next and then Is_Code (A) and then (Kind /= RISC_V or else Code (A) /= 0) loop
                  A := A + 2;
               end loop;
               Next := Word'Min (Next, A);
               Subprograms (I).Size := Natural (Next - Address);
            end;
         end if;
      end loop;
   end Load;

   procedure Unload is
   begin
      Free (File);
      Parts.Clear;
      Marks.Clear;
      Subprograms.Clear;
      Objects.Clear;
      Listed := -1;
   end Unload;

end Program_Image;
