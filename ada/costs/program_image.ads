--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Bridge;
with Interfaces;

--  The ELF file of a program for Thumb (ARMv6-M), AVR or RISC-V with 32 bits: its code, its symbols, and what in the
--  code is data. Costs loads it; Stack_Flow and Debug_Lines read from it. There is one file at a time.
--
--  An address is one of the program's memory, a position one in the file, from 0 on. Addresses of code count bytes, on
--  AVR too, where the processor counts words of two bytes; on Thumb they are without the lowest bit, which only says
--  "Thumb".
--  References: Tool Interface Standard (TIS), Executable and Linking Format (ELF) Specification; for the
--  symbols $t and $d "ELF for the Arm Architecture", for $x and $d "RISC-V ABIs Specification".
package Program_Image with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;
   subtype Word is Interfaces.Unsigned_32;
   subtype Half is Interfaces.Unsigned_16;
   type Processors is (Thumb, AVR, RISC_V);

   --  Not a 32-bit little-endian ELF file, or for another processor
   Not_Supported : exception;

   --  Copies Data and fills Subprograms and Objects. Raises Not_Supported, or Constraint_Error if the file is damaged;
   --  Unload has to be called then too.
   procedure Load (Data : Bridge.Bytes);

   --  Frees the file and empties Subprograms and Objects; harmless if nothing is loaded
   procedure Unload;

   function Processor return Processors;

   --  A part of the file. Positions count from 0.
   type Section is record
      Offset, Size : Natural := 0;
   end record;

   --  Of type SHT_PROGBITS; empty if there is none
   function Find (Name : String) return Section;

   --  U8, U16, U32 and Text: numbers are little-endian, a text goes up to the next zero byte. A position outside the
   --  file raises Constraint_Error.
   function U8 (At_Offset : Natural) return Natural;
   function U16 (At_Offset : Natural) return Natural;
   function U32 (At_Offset : Natural) return Word;
   function Text (At_Offset : Natural) return String;

   --  From here to Constant_At: code, by address. Code_First and Code_Last: the whole range that holds code
   function Code_First return Word;
   function Code_Last return Word;

   --  A possible place of an instruction, not data between code
   function Is_Code (Address : Word) return Boolean;

   --  Only means something where Is_Code is true
   function Code (Address : Word) return Half;

   --  A 32-bit word next to the code. False, and Value is 0, if the address is not in a section with code
   function Constant_At (Address : Word; Value : out Word) return Boolean;

   --  The same for all that the file loads into memory, as it is when the program starts
   function Word_At (Address : Word; Value : out Word) return Boolean;

   type Subprogram is record
      Name    : Unbounded_String;
      Address : Word := 0;
      Size    : Natural := 0;                               --  up to the next one if the file does not say
      Sized   : Boolean := False;                           --  the file says
   end record;
   package Subprogram_Vectors is new Ada.Containers.Vectors (Natural, Subprogram);

   --  By address, each address once. Those of the symbol table are sorted. Entry_At adds others at the end, so an index
   --  stays valid.
   Subprograms : Subprogram_Vectors.Vector;

   --  Variables and constants of the symbol table, by address; several may start at one address.
   Objects : Subprogram_Vectors.Vector;

   None : constant Integer := -1;

   --  These three return an index in Subprograms, or None. Holder and Starting only know those of the symbol table.
   --  Holder: the last one that starts at or before this address. It does not ask whether the address is still within
   --  the size.
   --  Starting: the one that starts exactly there.
   --  Entry_At: the same, or a new one at the end: assembler code calls into the middle of itself. A new one is called
   --  "name+12" after its holder; None is the answer only before the first subprogram.
   function Holder (Address : Word) return Integer;
   function Starting (Address : Word) return Integer;
   function Entry_At (Address : Word) return Integer;

   --  An index in Objects: the one whose bytes include the address, or None
   function Object_At (Address : Word) return Integer;

end Program_Image;
