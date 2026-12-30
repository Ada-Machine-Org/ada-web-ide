--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Bridge;

--  The name git gives to the contents of a file: SHA-1 of "blob <length>", a zero and the bytes.
--  src/platform/alire.js compares it with the one in GitHub's list of files before it uses a file, and also takes
--  it as a checksum for the sources and settings of a crate.
package Git_Blob is

   --  40 hexadecimal digits in lower case
   function Name (Data : Bridge.Bytes) return String;

end Git_Blob;
