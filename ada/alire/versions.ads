--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Versions and sets of versions as Alire writes them: ^1.2, ~0.3, >=1 & <3, 1.0.0 | /=2.0, *.
--  ^ keeps the major number, also when that is 0; ~ keeps major and minor. A bare version means exactly that one,
--  as with "=".
--  & binds more strongly than |; there are also "!" for not, parentheses, "any" for "*", and the signs for "at least",
--  "at most", "not equal" and "not" from Unicode.
--  Versions follow https://semver.org, but the second and third number may be left out and then count as 0.
--  Solver, Releases and Alire use this.
package Versions is

   --  A version or a set cannot be read; the message quotes it
   Error : exception;

   --  Numbers may have up to 15 digits; zeros in front of them are accepted
   function Is_Version (S : String) return Boolean;

   --  With all three numbers: 1.6 -> 1.6.0, 1.6-rc1 -> 1.6.0-rc1. S has to be a version.
   function Whole (S : String) return String;

   --  By the rules of semver.org: a pre-release comes before its release, and build metadata do not count.
   --  Raises Error if L or R is not a version.
   function Is_Less (L, R : String) return Boolean;

   --  Neither is less than the other: 1.0 and 1.0.0+x are the same. Raises Error like Is_Less.
   function Is_Same (L, R : String) return Boolean;

   --  Whether Set can be read
   function Is_Set (Set : String) return Boolean;

   --  Raises Error if Set cannot be read, or if it compares with something and Version is not a version
   function Is_In (Version, Set : String) return Boolean;

   --  The set that "alr with" writes: ^1.2.3 or ~0.2.3, without build metadata. Raises Error if it is not a version.
   function Caret (Version : String) return String;

   --  Whether Set is written as "*" or "any". Other sets may allow everything too.
   function Is_Any (Set : String) return Boolean;

end Versions;
