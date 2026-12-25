--  SPDX-License-Identifier: AGPL-3.0-or-later
--  Versions and sets of versions as Alire writes them: ^1.2, ~0.3, >=1 & <3, 1.0.0 | /=2.0, *.
--  ^ keeps the major number, also when that is 0; ~ keeps major and minor. A bare version means exactly that one.

package Versions is

   Error : exception;

   function Is_Version (S : String) return Boolean;
   function Whole (S : String) return String;                     --  with all three numbers: 1.6 -> 1.6.0
   function Is_Less (L, R : String) return Boolean;
   --  by the rules of semver.org; build metadata do not count
   function Is_Same (L, R : String) return Boolean;

   function Is_Set (Set : String) return Boolean;                 --  whether it can be read
   function Is_In (Version, Set : String) return Boolean;         --  Error if Set cannot be read
   function Caret (Version : String) return String;               --  what "alr with" writes: ^1.2.3 or ~0.2.3
   function Is_Any (Set : String) return Boolean;

end Versions;
