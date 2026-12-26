--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Reads TOML 1.0. Tables become JSON objects; dates, times, inf and nan become strings.

with JSON;

package TOML is

   Error : exception;                           --  "line 12: ..."

   function Parse (Text : String) return JSON.Value;

end TOML;
