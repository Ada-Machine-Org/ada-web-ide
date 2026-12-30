--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Program_Image;

--  The names of the registers of a chip, read from the register packages of Ada Machine: specifications like
--  RP2040_PAC.SIO, in which a register is a variable with an address. So the names are those a program would use, and
--  no address is written down twice. Listings asks it what stands at an address.
--
--  It understands what these packages contain: "Base : constant System.Address := System'To_Address (16#...#)",
--  variables with "Address => Base + 16#...#", "Address => Base" or "Address => System'To_Address (...)", and arrays
--  and records with a layout as their types. All else is passed over, so a register may be missing, but none is named
--  that is not there.
package Chip_Registers with SPARK_Mode => Off is

   subtype Word is Program_Image.Word;

   --  Takes the registers of one more specification. Text that is no such thing adds nothing.
   procedure Add (Text : String);

   procedure Clear;

   --  "SIO.GPIO_OUT_SET", "IO_Bank0.Pins (4).Ctrl", or "" if no register starts there
   function Name_At (Address : Word) return String;

   --  For an address in a block whose package gives a Base: "UART0" at the base itself, "UART0+0x48" behind it.
   --  "" elsewhere. A block is taken to have 4096 bytes.
   function Block_At (Address : Word) return String;

end Chip_Registers;
