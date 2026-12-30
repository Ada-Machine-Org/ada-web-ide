--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;

--  Reads TOML 1.0 (https://toml.io/en/v1.0.0), the format of Alire's manifests, for package Alire.
--  Tables become JSON objects, arrays of tables become arrays of objects; dates, times, inf and nan become strings.
--  All numbers become JSON.Number, a Long_Float, so integers beyond 2 ** 53 are not exact.
--  It does not find every mistake: line ends and a last comma in an inline table are accepted, for example.
package TOML is

   --  The message is "line 12: ...", with lines from 1 on
   Error : exception;

   --  Text is UTF-8, with or without a byte order mark. The answer is an object, with its members in the order of the
   --  file.
   function Parse (Text : String) return JSON.Value;

end TOML;
