--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The name git gives to the contents of a file: SHA-1 of "blob <length>", a zero and the bytes.

with Bridge;

package Git_Blob is

   function Name (Data : Bridge.Bytes) return String;             --  40 hexadecimal digits

end Git_Blob;
