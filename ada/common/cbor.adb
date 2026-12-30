--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

package body CBOR with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   use Interfaces;

   --  The major types of RFC 8949, 3.1, as far as they are used
   Unsigned_Major : constant := 0;
   Negative_Major : constant := 1;
   Text_Major     : constant := 3;
   Array_Major    : constant := 4;
   Map_Major      : constant := 5;
   Simple_Major   : constant := 7;

   --  Whole first bytes
   False_Head  : constant := 16#F4#;
   True_Head   : constant := 16#F5#;
   Null_Head   : constant := 16#F6#;
   Double_Head : constant := 16#FB#;

   --  A double is 1 bit sign, 11 bits exponent with 1023 added, 52 bits fraction. An exponent of 2047 stands for
   --  infinity and NaN. Below 2 ** 53 the number is whole if only as many bits of the fraction are used as the exponent
   --  moves before the point.
   function Is_Double (Bits : Unsigned_64) return Boolean is
      Exponent : constant Unsigned_64 := Shift_Right (Bits, 52) and 2047;
      Fraction : constant Unsigned_64 := Bits and (2**52 - 1);
   begin
      if Exponent = 2047 then
         return False;
      elsif Exponent > 1075 then
         return True;
      elsif Exponent >= 1023 then
         return (Shift_Left (Fraction, Natural (Exponent - 1023)) and (2**52 - 1)) /= 0;
      else
         return Exponent /= 0 or else Fraction /= 0;
      end if;
   end Is_Double;

   --  Size bytes from Next on, the highest first
   procedure Read_Number (Data : String; Next : in out Positive; Size : Positive; N : out Unsigned_64)
   with
     Always_Terminates,
     Pre  => Data'First = 1 and then Data'Last <= Max_Size and then Size <= 8 and then Next <= Data'Last + 1
       and then Size <= Data'Last + 1 - Next,
     Post => Next = Next'Old + Size
   is
   begin
      N := 0;
      for I in Next .. Next + Size - 1 loop
         N := Shift_Left (N, 8) or Character'Pos (Data (I));
      end loop;
      Next := Next + Size;
   end Read_Number;

   --  The number that belongs to the first byte of an item: its lowest five bits, Low, or what follows them
   procedure Read_Argument
     (Data : String; Next : in out Positive; Low : Unsigned_64; N : out Unsigned_64; Fault : out Faults)
   with
     Always_Terminates,
     Pre  => Data'First = 1 and then Data'Last <= Max_Size and then Next <= Data'Last + 1,
     Post => Next in Next'Old .. Data'Last + 1
   is
      Size     : Positive;
      Smallest : Unsigned_64;
   begin
      N := 0;
      Fault := None;
      case Low is
         when 0 .. 23 =>
            N := Low;
            return;
         when 24 =>
            Size := 1;
            Smallest := 24;
         when 25 =>
            Size := 2;
            Smallest := 2**8;
         when 26 =>
            Size := 4;
            Smallest := 2**16;
         when 27 =>
            Size := 8;
            Smallest := 2**32;
         when others =>
            Fault := Not_Used_Here;
            return;
      end case;
      if Size > Data'Last + 1 - Next then
         Fault := Ends_Early;
         return;
      end if;
      Read_Number (Data, Next, Size, N);
      if N < Smallest then
         Fault := Not_Shortest;
      end if;
   end Read_Argument;

   --  Table 3-7 of the Unicode standard: no longer forms than needed, no surrogates, nothing beyond U+10FFFF
   function Is_UTF_8 (Data : String; First : Positive; Last : Natural) return Boolean
   with Pre => Data'First = 1 and then Data'Last <= Max_Size and then Last <= Data'Last
   is
      I : Positive := First;

      --  Data (At_Place) is there and one of Low .. High
      function Within (At_Place : Positive; Low, High : Character) return Boolean is
        (At_Place <= Last and then Data (At_Place) in Low .. High)
      with Pre => Last <= Data'Last and then Data'First = 1;

      --  A byte that continues a character
      Low  : constant Character := Character'Val (16#80#);
      High : constant Character := Character'Val (16#BF#);
   begin
      while I <= Last loop
         pragma Loop_Invariant (I >= First);
         pragma Loop_Variant (Increases => I);
         case Character'Pos (Data (I)) is
            when 0 .. 16#7F# =>
               I := I + 1;
            when 16#C2# .. 16#DF# =>
               if not Within (I + 1, Low, High) then
                  return False;
               end if;
               I := I + 2;
            when 16#E0# .. 16#EF# =>
               if not Within
                 (I + 1,
                  (if Character'Pos (Data (I)) = 16#E0# then Character'Val (16#A0#) else Low),
                  (if Character'Pos (Data (I)) = 16#ED# then Character'Val (16#9F#) else High))
                 or else not Within (I + 2, Low, High)
               then
                  return False;
               end if;
               I := I + 3;
            when 16#F0# .. 16#F4# =>
               if not Within
                 (I + 1,
                  (if Character'Pos (Data (I)) = 16#F0# then Character'Val (16#90#) else Low),
                  (if Character'Pos (Data (I)) = 16#F4# then Character'Val (16#8F#) else High))
                 or else not Within (I + 2, Low, High)
                 or else not Within (I + 3, Low, High)
               then
                  return False;
               end if;
               I := I + 4;
            when others =>
               return False;
         end case;
      end loop;
      return True;
   end Is_UTF_8;

   procedure Read (Data : String; Next : in out Positive; Found : out Item; Fault : out Faults) is
      Head : Unsigned_64;
      N    : Unsigned_64;
      Left : Natural;                           --  bytes behind what was read, or pairs that fit there
   begin
      Found := (others => <>);
      Fault := None;
      if Next > Data'Last then
         Fault := Ends_Early;
         return;
      end if;
      Head := Character'Pos (Data (Next));
      Next := Next + 1;

      if Shift_Right (Head, 5) = Simple_Major then
         case Head is
            when Null_Head =>
               null;
            when False_Head | True_Head =>
               Found.Kind := Boolean_Item;
               Found.Flag := Head = True_Head;
            when Double_Head =>
               if Data'Last + 1 - Next < 8 then
                  Fault := Ends_Early;
                  return;
               end if;
               Read_Number (Data, Next, 8, N);
               if not Is_Double (N) then
                  Fault := Not_A_Double;
                  return;
               end if;
               Found.Kind := Double_Item;
               Found.Bits := N;
            when others =>
               Fault := Not_Used_Here;
         end case;
         return;
      end if;

      Read_Argument (Data, Next, Head and 31, N, Fault);
      if Fault /= None then
         return;
      end if;
      Left := Data'Last + 1 - Next;
      case Shift_Right (Head, 5) is
         when Unsigned_Major =>
            if N <= Max_Integer then
               Found.Kind := Integer_Item;
               Found.Number := Whole_Number (N);
            else
               Fault := Number_Too_Large;
            end if;
         when Negative_Major =>
            if N < Max_Integer then
               Found.Kind := Integer_Item;
               Found.Number := -1 - Whole_Number (N);
            else
               Fault := Number_Too_Large;
            end if;
         when Text_Major =>
            if N > Unsigned_64 (Left) then
               Fault := Ends_Early;
               return;
            end if;
            declare
               First : constant Positive := Next;
               Last  : constant Natural := Next - 1 + Natural (N);
            begin
               pragma Assert (Last <= Data'Last);
               if Is_UTF_8 (Data, First, Last) then
                  Found.Kind := Text_Item;
                  Found.First := First;
                  Found.Last := Last;
                  Next := Last + 1;
               else
                  Fault := Not_UTF_8;
               end if;
            end;
         when Array_Major | Map_Major =>
            --  each element takes at least one byte
            if Shift_Right (Head, 5) = Map_Major then
               Left := Left / 2;
            end if;
            if N <= Unsigned_64 (Left) then
               Found.Kind := (if Shift_Right (Head, 5) = Map_Major then Map_Item else Array_Item);
               Found.Count := Natural (N);
               pragma Assert (Found.Count <= Left);
            else
               Fault := Ends_Early;
            end if;
         when others =>
            Fault := Not_Used_Here;
      end case;
   end Read;

   --  Makes room for Size more bytes. At least doubles it, so that writing n bytes copies fewer than 2 * n in all.
   procedure Reserve (B : in out Buffer; Size : Natural)
   with
     Always_Terminates,
     Pre  => Is_Valid (B) and then Size <= Max_Size - B.Length,
     Post =>
       Is_Valid (B) and then B.Length = B.Length'Old
         and then B.Data /= null and then B.Data'Last >= B.Length + Size
   is
   begin
      if B.Data /= null and then Size <= B.Data'Last - B.Length then
         return;
      end if;
      declare
         Data : constant Text_Access := new String'(1 .. Integer'Max (256, 2 * (B.Length + Size)) => ' ');
      begin
         if B.Data /= null then
            Data (1 .. B.Length) := B.Data (1 .. B.Length);
            Free (B.Data);
         end if;
         B.Data := Data;
      end;
   end Reserve;

   --  One byte and the Size lowest bytes of N, the highest first
   procedure Put_Bytes (B : in out Buffer; First : Unsigned_8; N : Unsigned_64; Size : Natural)
   with
     Always_Terminates,
     Pre  => Is_Valid (B) and then Size <= 8 and then Size < Max_Size - B.Length,
     Post => Is_Valid (B) and then B.Length = B.Length'Old + 1 + Size
   is
   begin
      Reserve (B, 1 + Size);
      B.Data (B.Length + 1) := Character'Val (First);
      for I in 1 .. Size loop
         B.Data (B.Length + 1 + I) := Character'Val (Shift_Right (N, 8 * (Size - I)) and 255);
         pragma Loop_Invariant (Is_Valid (B) and then B.Data /= null and then B.Data'Last >= B.Length + 1 + Size);
      end loop;
      B.Length := B.Length + 1 + Size;
   end Put_Bytes;

   --  The beginning of an item, in its shortest form
   procedure Put_Head (B : in out Buffer; Major : Unsigned_8; N : Unsigned_64)
   with
     Always_Terminates,
     Pre  => Is_Valid (B) and then Has_Room (B) and then Major < 7,
     Post => Is_Valid (B) and then B.Length in B.Length'Old + 1 .. B.Length'Old + Max_Head
   is
      First : constant Unsigned_8 := 32 * Major;
   begin
      if N < 24 then
         Put_Bytes (B, First + Unsigned_8 (N), 0, 0);
      elsif N < 2**8 then
         Put_Bytes (B, First + 24, N, 1);
      elsif N < 2**16 then
         Put_Bytes (B, First + 25, N, 2);
      elsif N < 2**32 then
         Put_Bytes (B, First + 26, N, 4);
      else
         Put_Bytes (B, First + 27, N, 8);
      end if;
   end Put_Head;

   procedure Put_Null (B : in out Buffer) is
   begin
      Put_Bytes (B, Null_Head, 0, 0);
   end Put_Null;

   procedure Put (B : in out Buffer; Flag : Boolean) is
   begin
      Put_Bytes (B, (if Flag then True_Head else False_Head), 0, 0);
   end Put;

   procedure Put (B : in out Buffer; Number : Whole_Number) is
   begin
      if Number >= 0 then
         Put_Head (B, Unsigned_Major, Unsigned_64 (Number));
      else
         Put_Head (B, Negative_Major, Unsigned_64 (-1 - Number));
      end if;
   end Put;

   procedure Put_Double (B : in out Buffer; Bits : Unsigned_64) is
   begin
      Put_Bytes (B, Double_Head, Bits, 8);
   end Put_Double;

   procedure Put (B : in out Buffer; Text : String) is
   begin
      Put_Head (B, Text_Major, Text'Length);
      if Text'Length > 0 then
         Reserve (B, Text'Length);
         B.Data (B.Length + 1 .. B.Length + Text'Length) := Text;
         B.Length := B.Length + Text'Length;
      end if;
   end Put;

   procedure Put_Array (B : in out Buffer; Count : Natural) is
   begin
      Put_Head (B, Array_Major, Unsigned_64 (Count));
   end Put_Array;

   procedure Put_Map (B : in out Buffer; Count : Natural) is
   begin
      Put_Head (B, Map_Major, Unsigned_64 (Count));
   end Put_Map;

   procedure Clear (B : in out Buffer; Kept : Natural := 0) is
   begin
      if B.Data /= null and then B.Data'Last > Kept then
         Free (B.Data);
      end if;
      B.Length := 0;
   end Clear;

end CBOR;
