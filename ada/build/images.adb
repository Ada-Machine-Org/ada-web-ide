--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Unchecked_Deallocation;
with Bridge;     use Bridge;
with Interfaces; use Interfaces;

package body Images is

   use type Byte;
   use type JSON.Number;

   type Bytes_Access is access Bytes;
   procedure Free is new Ada.Unchecked_Deallocation (Bytes, Bytes_Access);

   --  The number of Size bytes at Offset, counted from 0, low byte first
   function Word (B : Bytes; Offset : Unsigned_32; Size : Positive := 4) return Unsigned_32 is
      R : Unsigned_32 := 0;
   begin
      for I in reverse 0 .. Size - 1 loop
         R := Shift_Left (R, 8) or Unsigned_32 (B (B'First + Natural (Offset) + I));
      end loop;
      return R;
   end Word;

   --  A loadable part of the program: where it runs, where it lies in flash, and its bytes in the file. Memory has the
   --  size it takes there, Size that in the file.
   type Segment is record
      Address, Flash, Offset, Size, Memory : Unsigned_32;
   end record;
   package Segment_Vectors is new Ada.Containers.Vectors (Positive, Segment);

   --  In the order of their flash addresses; those with the same one stay as they are in the file.
   function Segments (Elf : Bytes) return Segment_Vectors.Vector is
      Table   : constant Unsigned_32 := Word (Elf, 28);
      Size    : constant Unsigned_32 := Word (Elf, 42, 2);
      Entries : constant Natural := Natural (Word (Elf, 44, 2));
   begin
      return List : Segment_Vectors.Vector do
         for I in 0 .. Entries - 1 loop
            declare
               P     : constant Unsigned_32 := Table + Unsigned_32 (I) * Size;
               S     : constant Segment :=
                 (Address => Word (Elf, P + 8),
                  Flash   => Word (Elf, P + 12),
                  Offset  => Word (Elf, P + 4),
                  Size    => Word (Elf, P + 16),
                  Memory  => Word (Elf, P + 20));
               Place : Positive := 1;
            begin
               if Word (Elf, P) = 1 and then S.Memory > 0 then
                  while Place <= List.Last_Index and then List (Place).Flash <= S.Flash loop
                     Place := Place + 1;
                  end loop;
                  List.Insert (Place, S);
               end if;
            end;
         end loop;
      end return;
   end Segments;

   Max_Flash : constant := 2**24;                 --  more than any of the boards has

   --  The bytes in flash from the first segment to the last, with zeros between them. The caller frees them.
   function Flat (Elf : Bytes; Parts : Segment_Vectors.Vector) return Bytes_Access is
      First : Unsigned_32 := Unsigned_32'Last;
      Last  : Unsigned_32 := 0;
      Image : Bytes_Access;
   begin
      for S of Parts loop
         if S.Size > 0 then
            First := Unsigned_32'Min (First, S.Flash);
            Last := Unsigned_32'Max (Last, S.Flash + S.Size);
         end if;
      end loop;
      if Last <= First then
         raise Constraint_Error with "the program is empty";
      elsif Last - First > Max_Flash then
         raise Constraint_Error with "the linker put a part of the program where nothing loads it";
      end if;
      Image := new Bytes'(1 .. Natural (Last - First) => 0);
      for S of Parts loop
         if S.Size > 0 then
            Image (Natural (S.Flash - First) + 1 .. Natural (S.Flash - First + S.Size)) :=
              Elf (Elf'First + Natural (S.Offset) .. Elf'First + Natural (S.Offset + S.Size) - 1);
         end if;
      end loop;
      return Image;
   end Flat;

   --  The boot ROM of the RP2040 runs the first 252 bytes only if the word behind them is their CRC-32 (RP2040
   --  Datasheet, 2.8.1.3.1).
   function Is_Startable (Image : Bytes) return Boolean is
      CRC : Unsigned_32 := 16#FFFF_FFFF#;
   begin
      for B of Image (1 .. 252) loop
         CRC := CRC xor Shift_Left (Unsigned_32 (B), 24);
         for Bit in 1 .. 8 loop
            CRC :=
              (if (CRC and 16#8000_0000#) /= 0 then Shift_Left (CRC, 1) xor 16#04C1_1DB7# else Shift_Left (CRC, 1));
         end loop;
      end loop;
      return CRC = Word (Image, 252);
   end Is_Startable;

   --  USB Flashing Format (github.com/microsoft/uf2): blocks of 512 bytes, each with a header of 32 bytes, 256 bytes
   --  for an address in flash, and a mark at its end. The caller frees them.
   function UF2 (Image : Bytes) return Bytes_Access is
      Flash  : constant := 16#1000_0000#;
      RP2040 : constant := 16#E48B_FF56#;
      Blocks : constant Natural := (Image'Length + 255) / 256;
      File   : constant Bytes_Access := new Bytes'(1 .. Blocks * 512 => 0);

      procedure Put (Offset : Natural; W : Unsigned_32) is
      begin
         for I in 0 .. 3 loop
            File (Offset + I + 1) := Byte (Shift_Right (W, 8 * I) and 16#FF#);
         end loop;
      end Put;

   begin
      for I in 0 .. Blocks - 1 loop
         declare
            At_Block : constant Natural := 512 * I;
            Size     : constant Natural := Natural'Min (256, Image'Length - 256 * I);
         begin
            Put (At_Block, 16#0A32_4655#);
            Put (At_Block + 4, 16#9E5D_5157#);
            --  16#2000#: the last word of the header names the chip
            Put (At_Block + 8, 16#2000#);
            Put (At_Block + 12, Flash + 256 * Unsigned_32 (I));
            Put (At_Block + 16, 256);
            Put (At_Block + 20, Unsigned_32 (I));
            Put (At_Block + 24, Unsigned_32 (Blocks));
            Put (At_Block + 28, RP2040);
            File (At_Block + 33 .. At_Block + 32 + Size) :=
              Image (Image'First + 256 * I .. Image'First + 256 * I + Size - 1);
            Put (At_Block + 508, 16#0AB1_6F30#);
         end;
      end loop;
      return File;
   end UF2;

   --  Intel HEX with 16 bytes in each line, and lines that end with CR and LF. Addresses have 16 bits. The caller frees
   --  it.
   function Hex (Image : Bytes) return Bytes_Access is
      The_End : constant String := ":00000001FF" & ASCII.CR & ASCII.LF;
      Lines   : constant Natural := (Image'Length + 15) / 16;
      File    : constant Bytes_Access := new Bytes (1 .. 13 * Lines + 2 * Image'Length + The_End'Length);
      Last    : Natural := 0;
      Sum     : Byte := 0;

      procedure Put (C : Character) is
      begin
         Last := Last + 1;
         File (Last) := Character'Pos (C);
      end Put;

      procedure Put (B : Byte) is
         Digit : constant String := "0123456789ABCDEF";
      begin
         Put (Digit (Natural (B / 16) + 1));
         Put (Digit (Natural (B mod 16) + 1));
         Sum := Sum + B;
      end Put;

   begin
      for L in 0 .. Lines - 1 loop
         declare
            From : constant Natural := 16 * L;
            Size : constant Natural := Natural'Min (16, Image'Length - From);
         begin
            Sum := 0;
            Put (':');
            Put (Byte (Size));
            Put (Byte (From / 256 mod 256));
            Put (Byte (From mod 256));
            Put (Byte'(0));
            for I in 0 .. Size - 1 loop
               Put (Image (Image'First + From + I));
            end loop;
            Put (-Sum);
            Put (ASCII.CR);
            Put (ASCII.LF);
         end;
      end loop;
      for C of The_End loop
         Put (C);
      end loop;
      return File;
   end Hex;

   procedure Make (Board : String; Elf : Bytes; Result : JSON.Value) is
      Parts       : constant Segment_Vectors.Vector := Segments (Elf);
      Flash, RAM  : JSON.Number := 0.0;
      Image, File : Bytes_Access;

      --  Where the RAM begins in the addresses of the linker. All of a program for the ESP32-C3 lies there. That chip has
      --  the same RAM at two addresses, for data and for instructions. The linker script leaves gaps at one where
      --  something lies at the other, so what the program takes is the end of its data.
      RAM_At : constant Unsigned_32 :=
        (if Board = "pico" then 16#2000_0000# elsif Board = "uno" then 16#80_0000# else 16#3FC8_0000#);
   begin
      for S of Parts loop
         Flash := Flash + JSON.Number (S.Size);
         if Board = "esp32c3" then
            if S.Address in RAM_At .. RAM_At + 2**20 then
               RAM := JSON.Number'Max (RAM, JSON.Number (S.Address - RAM_At + S.Memory));
            end if;
         elsif S.Address >= RAM_At then
            RAM := RAM + JSON.Number (S.Memory);
         end if;
      end loop;
      Result.Set ("ram", JSON.To_Value (RAM));
      Result.Set ("frames", Stack_Frames (Elf));
      if Board = "esp32c3" then
         Result.Set ("name", "main.bin");
         return;
      end if;
      Result.Set ("flash", JSON.To_Value (Flash));
      Result.Set ("name", (if Board = "pico" then "main.uf2" else "main.hex"));
      Image := Flat (Elf, Parts);
      if Board = "pico" and then not Is_Startable (Image.all) then
         Free (Image);
         raise Not_Startable with "boot2 checksum is wrong: the Pico would not start this image";
      end if;
      File := (if Board = "pico" then UF2 (Image.all) else Hex (Image.all));
      Result.Set ("image", Image'Length);
      declare
         Both : Bytes_Access := new Bytes (1 .. Image'Length + File'Length);
      begin
         Both (1 .. Image'Length) := Image.all;
         Both (Image'Length + 1 .. Both'Last) := File.all;
         Free (Image);
         Free (File);
         Answer (Both.all);
         Free (Both);
      end;
   end Make;

   function Stack_Frames (Elf : Bytes) return JSON.Value is

      type Section is record
         Name, Kind, Offset, Size, Link : Unsigned_32 := 0;
      end record;
      package Name_Maps is new Ada.Containers.Ordered_Maps (Unsigned_32, Unsigned_32);

      --  Number tells apart frames of the same size: they stay in the order of the file.
      type Frame is record
         Size    : JSON.Number;
         Number  : Natural;
         Address : Unsigned_32;
      end record;
      function "<" (A, B : Frame) return Boolean is
        (A.Size > B.Size or else (A.Size = B.Size and then A.Number < B.Number));
      package Frame_Vectors is new Ada.Containers.Vectors (Positive, Frame);
      package Sorting is new Frame_Vectors.Generic_Sorting;

      Table      : constant Unsigned_32 := Word (Elf, 32);
      Entry_Size : constant Unsigned_32 := Word (Elf, 46, 2);
      Count      : constant Unsigned_32 := Word (Elf, 48, 2);

      function Section_At (I : Unsigned_32) return Section is
         P : constant Unsigned_32 := Table + I * Entry_Size;
      begin
         return
           (Name   => Word (Elf, P),
            Kind   => Word (Elf, P + 4),
            Offset => Word (Elf, P + 16),
            Size   => Word (Elf, P + 20),
            Link   => Word (Elf, P + 24));
      end Section_At;

      --  The text up to the next zero byte
      function Text (Of_Section : Section; Offset : Unsigned_32) return String is
         First : constant Natural := Elf'First + Natural (Of_Section.Offset + Offset);
         Last  : Natural := First;
      begin
         while Last <= Elf'Last and then Elf (Last) /= 0 loop
            Last := Last + 1;
         end loop;
         return To_String (Elf (First .. Last - 1));
      end Text;

      --  AVR (83) has 16-bit addresses in that section. On Thumb bit 0 of a symbol is a mark.
      Is_AVR : constant Boolean := Word (Elf, 18, 2) = 83;
      Wide   : constant Unsigned_32 := (if Is_AVR then 2 else 4);
      Names  : constant Section := Section_At (Word (Elf, 50, 2));

      Symbol_Names : Section;
      Subprograms  : Name_Maps.Map;
      Frames       : Frame_Vectors.Vector;
      P            : Unsigned_32;
   begin
      for I in 1 .. Count loop
         declare
            S : constant Section := Section_At (I - 1);
         begin
            --  The symbol table: 16 bytes for each symbol, with its name at 0, its address at 4 and its sort at 12.
            --  A sort of 2 is a subprogram.
            if S.Kind = 2 then
               Symbol_Names := Section_At (S.Link);
               P := S.Offset;
               while P < S.Offset + S.Size loop
                  if (Word (Elf, P + 12, 1) and 15) = 2 then
                     Subprograms.Include
                       ((if Is_AVR then Word (Elf, P + 4) else Word (Elf, P + 4) and not 1), Word (Elf, P));
                  end if;
                  P := P + 16;
               end loop;
               exit;
            end if;
         end;
      end loop;
      for I in 1 .. Count loop
         declare
            S : constant Section := Section_At (I - 1);
         begin
            if Text (Names, S.Name) = ".stack_sizes" then
               P := S.Offset;
               while P < S.Offset + S.Size loop
                  declare
                     Address : constant Unsigned_32 := Word (Elf, P, Positive (Wide));
                     Size    : JSON.Number := 0.0;
                     Weight  : JSON.Number := 1.0;
                     B       : Unsigned_32;
                  begin
                     P := P + Wide;
                     loop
                        B := Word (Elf, P, 1);
                        P := P + 1;
                        Size := Size + JSON.Number (B and 127) * Weight;
                        Weight := Weight * 128.0;
                        exit when B < 128;
                     end loop;
                     Frames.Append (Frame'(Size, Natural (Frames.Length), Address));
                  end;
               end loop;
            end if;
         end;
      end loop;
      Sorting.Sort (Frames);
      return List : constant JSON.Value := JSON.New_Array do
         for F of Frames loop
            declare
               One  : constant JSON.Value := JSON.New_Object;
               Name : constant Name_Maps.Cursor := Subprograms.Find (F.Address);
            begin
               One.Set ("size", JSON.To_Value (F.Size));
               One.Set
                 ("name",
                  (if Name_Maps.Has_Element (Name) and then Text (Symbol_Names, Name_Maps.Element (Name)) /= ""
                   then JSON."+" (Text (Symbol_Names, Name_Maps.Element (Name)))
                   else JSON.Null_Value));
               List.Append (One);
            end;
         end loop;
      end return;
   end Stack_Frames;

end Images;
