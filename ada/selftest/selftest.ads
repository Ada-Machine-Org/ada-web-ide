--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  A module that only tests the bridge and the values of JSON; test/core.test.mjs calls it. The page does not load it.
--
--  Call   Arguments              Answer                                          Errors
--  echo   any value, any bytes   the same value, the bytes in reverse order
--  sum    [integers]             { sum }                                         JSON.Format_Error: not an integer
--                                                                                Constraint_Error: overflow
--  read   JSON text              the value it describes, by JSON.Files           JSON.Format_Error: not JSON
--  write  any value              its JSON text, by JSON.Files
--  same   [any value, another]   true if JSON.Same says so
--  nested n                      null in n arrays                                JSON.Format_Error: too deep to send
--  infinite n                    the largest number times n                      if that is infinite
--  Any other name raises Constraint_Error, "no call ...".
--  Nothing is kept from one call to the next; src/core/ada.js relies on that after a breakdown.
package Selftest is
   pragma Elaborate_Body;
end Selftest;
