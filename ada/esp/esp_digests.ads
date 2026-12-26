--  SPDX-License-Identifier: AGPL-3.0-or-later
with Octets; use Octets;

--  SHA-256 (FIPS 180-4) at the end of an image (Esp_Image), MD5 (RFC 1321) to compare the flash with it
--  (Esp_Loader). Both are what the boot ROM of the ESP32-C3 uses.
--
--  SPARK: proved to have no run-time error. That the digests are right is tested, not proved.
package Esp_Digests with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   Max_Length : constant := 2**28;  --  bytes, far more than any image has

   --  The digest as bytes, in the order in which it is usually written
   function SHA_256 (Data : Bytes) return Bytes
   with Pre => Data'Length <= Max_Length, Post => SHA_256'Result'First = 1 and then SHA_256'Result'Last = 32;

   --  The digest in lower case hexadecimal
   function MD5 (Data : Bytes) return String
   with Pre => Data'Length <= Max_Length, Post => MD5'Result'First = 1 and then MD5'Result'Last = 32;

end Esp_Digests;
