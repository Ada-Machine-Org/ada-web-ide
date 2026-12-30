--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Stands in for GNATCOLL's memory debugger; only GNATCOLL.Traces asks for these figures.
package GNATCOLL.Memory is

   type Byte_Count is range 0 .. 2 ** 62;
   type Watermark_Info is record
      High, Current : Byte_Count := 0;
   end record;
   function Get_Ada_Allocations return Watermark_Info is (others => <>);
   function Get_Allocations return Watermark_Info is (others => <>);

end GNATCOLL.Memory;
