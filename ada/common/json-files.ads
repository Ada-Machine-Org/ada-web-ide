--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Values as JSON text (RFC 8259), for files that people or other programs read and write: locks, manifests, settings.
--  Between the page and the modules values pass as CBOR, see JSON.Wire. Only a module that uses this package carries
--  the code for it.
package JSON.Files with SPARK_Mode => Off is

   --  The value that Text describes, with nothing but blank space around it.
   --  If an object has a name twice, the last value counts. Half a surrogate pair (\ud800) becomes U+FFFD,
   --  whatever follows it. Whether Text is valid UTF-8 is not checked.
   --  Numbers are read a little more freely than the RFC allows, for example "01" and "1.".
   --  Format_Error: Text is not JSON, a number is too large, or values are nested deeper than Max_Depth.
   --  The message ends with the place, in bytes from 0 on.
   function Parse (Text : String) return Value;

   --  V as JSON on one line, without blanks. Integers below 9.0E15 are written in full, other numbers with an exponent
   --  and 15 to 17 significant digits, as many as it takes to read the same number back.
   function Image (V : Value) return String;

end JSON.Files;
