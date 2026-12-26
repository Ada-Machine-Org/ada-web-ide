--  SPDX-License-Identifier: AGPL-3.0-or-later
with Bridge; use Bridge;

--  SHA-256 (FIPS 180-4) at the end of an image (Esp_Image), MD5 (RFC 1321) to compare the flash with it
--  (Esp_Loader). Both are what the boot ROM of the ESP32-C3 uses.
package Esp_Digests is

   --  The digest as bytes, in the order in which it is usually written
   function SHA_256 (Data : Bytes) return Bytes with Post => SHA_256'Result'Length = 32;

   --  The digest in lower case hexadecimal
   function MD5 (Data : Bytes) return String with Post => MD5'Result'Length = 32;
end Esp_Digests;
