--  SPDX-License-Identifier: AGPL-3.0-or-later
--  SHA-256 (FIPS 180-4) at the end of an image, MD5 (RFC 1321) to compare the flash with it.
with Bridge; use Bridge;

package Esp_Digests is
   function SHA_256 (Data : Bytes) return Bytes with Post => SHA_256'Result'Length = 32;
   function MD5 (Data : Bytes) return String with Post => MD5'Result'Length = 32;    --  in lower case hexadecimal
end Esp_Digests;
