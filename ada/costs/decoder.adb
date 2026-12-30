--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Interfaces;

package body Decoder with SPARK_Mode => Off is

   use Interfaces;

   Digit : constant String := "0123456789abcdef";

   function Hex (W : Word) return String is
      S    : String (1 .. 10) := "0x00000000";
      Rest : Word := W;
      Last : Natural := 10;
   begin
      for I in reverse 3 .. 10 loop
         S (I) := Digit (Natural (Rest and 15) + 1);
         Rest := Shift_Right (Rest, 4);
         if S (I) /= '0' then
            Last := I;
         end if;
      end loop;
      return "0x" & S (Last .. 10);
   end Hex;

   function Image (N : Natural) return String is
      S : constant String := N'Image;
   begin
      return S (S'First + 1 .. S'Last);
   end Image;

   --  Count bits of W from First on, as a number and as a word
   function Field (W : Word; First, Count : Natural) return Natural
     is (Natural (Shift_Right (W, First) and (2 ** Count - 1)));
   function Bits (W : Word; First, Count : Natural) return Word
     is (Shift_Right (W, First) and (2 ** Count - 1));
   function Bit (W : Word; Place : Natural) return Boolean is ((Shift_Right (W, Place) and 1) = 1);

   --  The lowest Width bits of W, whose highest is a sign, as a word in two's complement
   function Signed (W : Word; Width : Positive) return Word
     is (Shift_Right_Arithmetic (Shift_Left (W, 32 - Width), 32 - Width));

   --  "-0x1f" for a word in two's complement
   function Signed_Hex (W : Word) return String is (if Bit (W, 31) then "-" & Hex (-W) else Hex (W));

   procedure Say (I : in out Instruction; Name : String; Operands : String := "") is
   begin
      I.Known := True;
      I.Name := To_Unbounded_String (Name);
      I.Operands := To_Unbounded_String (Operands);
   end Say;

   procedure Go (I : in out Instruction; Flow : Flows; Target : Word) is
   begin
      I.Flow := Flow;
      I.Targeted := True;
      I.Target := Target;
   end Go;

   --  What happens to a register, besides the text
   procedure Set (I : in out Instruction; To : Register; Effect : Effects := Nothing; From : Register := 0;
                  Amount : Word := 0; Other : Register := 0) is
   begin
      I.Written (To) := True;
      I.Effect := Effect;
      I.To := To;
      I.From := From;
      I.Other := Other;
      I.Amount := Amount;
   end Set;

   procedure Use_Memory (I : in out Instruction; Base : Register; Offset : Word := 0) is
   begin
      I.Based := True;
      I.Base := Base;
      I.Offset := Offset;
   end Use_Memory;

   --  A code that is no instruction leaves Known as it is.
   procedure Thumb (I : in out Instruction; Address, A, B : Word) is separate;
   procedure AVR (I : in out Instruction; Address, A, B : Word) is separate;
   procedure RISC_V (I : in out Instruction; Address, W : Word) is separate;

   function Decode (Processor : Program_Image.Processors; Address : Word; First, Second : Half) return Instruction is
      A : constant Word := Word (First);
      B : constant Word := Word (Second);
   begin
      return I : Instruction do
         case Processor is
            when Program_Image.Thumb  => Thumb (I, Address, A, B);
            when Program_Image.AVR    => AVR (I, Address, A, B);
            when Program_Image.RISC_V => RISC_V (I, Address, A or Shift_Left (B, 16));
         end case;
      end return;
   end Decode;

end Decoder;
