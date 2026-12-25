--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The ELF file of a program for Thumb (ARMv6-M) or AVR: its code, its symbols, and what in the code is data.

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Bridge;
with Interfaces;

package Program_Image with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;
   subtype Word is Interfaces.Unsigned_32;
   subtype Half is Interfaces.Unsigned_16;
   type Processors is (Thumb, AVR);

   Not_Supported : exception;

   procedure Load (Data : Bridge.Bytes);
   procedure Unload;
   function Processor return Processors;

   --  A part of the file. Positions count from 0.
   type Section is record
      Offset, Size : Natural := 0;
   end record;
   function Find (Name : String) return Section;            --  empty if there is none
   function U8 (At_Offset : Natural) return Natural;
   function U16 (At_Offset : Natural) return Natural;
   function U32 (At_Offset : Natural) return Word;
   function Text (At_Offset : Natural) return String;       --  up to the next zero byte

   --  Code, by address
   function Code_First return Word;                         --  the whole range that holds code
   function Code_Last return Word;
   --  a possible place of an instruction, not data between code
   function Is_Code (Address : Word) return Boolean;
   function Code (Address : Word) return Half;
   function Constant_At (Address : Word; Value : out Word) return Boolean;    --  a 32-bit word next to the code

   type Subprogram is record
      Name    : Unbounded_String;
      Address : Word := 0;
      Size    : Natural := 0;                               --  up to the next one if the file does not say
      Sized   : Boolean := False;                           --  the file says
   end record;
   package Subprogram_Vectors is new Ada.Containers.Vectors (Natural, Subprogram);
   Subprograms : Subprogram_Vectors.Vector;                 --  by address, each address once

   None : constant Integer := -1;
   function Holder (Address : Word) return Integer;         --  the last one that starts at or before this address
   function Starting (Address : Word) return Integer;       --  the one that starts exactly there
   --  the same, or a new one at the end: assembler code calls into the middle of itself
   function Entry_At (Address : Word) return Integer;

end Program_Image;
