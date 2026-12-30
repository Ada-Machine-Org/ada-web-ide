--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  Bytes, as they come from the page, a file or a board. They have a package of their own so that proved units can use
--  them: Bridge, which passes them, is not in SPARK. There they have the names Bridge.Byte and Bridge.Bytes too.
package Octets with SPARK_Mode is

   pragma Pure;

   type Byte is mod 2 ** 8;
   type Bytes is array (Positive range <>) of aliased Byte with Component_Size => 8;
   No_Bytes : constant Bytes (1 .. 0) := [others => 0];

end Octets;
