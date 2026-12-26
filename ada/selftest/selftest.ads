--  SPDX-License-Identifier: AGPL-3.0-or-later
package Selftest is
   --  A module that only tests the bridge and JSON; test/core.test.mjs calls it. It is not loaded by the page.
   --
   --  Call   Arguments              Answer                                          Errors
   --  echo   any value, any bytes   the same value, the bytes in reverse order
   --  sum    [integers]             { sum }                                         JSON.Format_Error: not an integer
   --                                                                                Constraint_Error: overflow
   --  Any other name raises Constraint_Error, "no call ...".
   pragma Elaborate_Body;
end Selftest;
