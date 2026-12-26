--  SPDX-License-Identifier: AGPL-3.0-or-later

with CBOR;

--  Values in the form in which they pass between the page and a module: the part of CBOR that the package
--  CBOR describes.
package JSON.Wire with SPARK_Mode => Off is

   --  The value that Data holds, and nothing after it. Data'First must be 1.
   --  Format_Error: Data is malformed or longer than CBOR.Max_Size, an object has a name twice, or values are nested
   --  deeper than Max_Depth. The message ends with the place, in bytes from 0 on. For a name that comes twice among
   --  more than 32, that is the place of the object.
   function Read (Data : String) return Value;

   --  Adds V to what Into holds. Whole numbers up to CBOR.Max_Integer are sent as integers, others as doubles.
   --  Format_Error: a number is not finite, values are nested deeper than Max_Depth, or Into would be longer than
   --  CBOR.Max_Size. A part of V may have been written then.
   procedure Write (Into : in out CBOR.Buffer; V : Value);

   --  How many bytes Write would add to an empty buffer. Format_Error as there.
   function Size (V : Value) return Natural;

end JSON.Wire;
