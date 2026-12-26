--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Vectors;

package Differences is
   --  The shortest way from one sequence to another, after Eugene W. Myers: "An O(ND) Difference Algorithm and Its
   --  Variations", Algorithmica 1 (1986). Merging uses it to find out what somebody has edited, and what has to be
   --  replaced on the screen. It compares numbers only: the caller gives equal elements equal numbers, and different
   --  elements different ones.

   package Number_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   type Hunk is record
      Old_First : Positive;                     --  what is replaced: Old_Count elements from here on
      Old_Count : Natural;
      New_First : Positive;                     --  what replaces it: New_Count elements from here on
      New_Count : Natural;
   end record;
   --  One place where the sequences differ. If Old_Count is 0, something is inserted in front of Old_First, which is
   --  one more than the length if that is at the end. The same holds for New_First if New_Count is 0. Not both counts
   --  are 0.

   package Hunk_Vectors is new Ada.Containers.Vectors (Positive, Hunk);

   Max_Distance : constant := 1_500;            --  sequences further apart are replaced where they differ, as a whole
   --  The distance is the number of elements deleted plus those inserted. The algorithm stores about half the square
   --  of it in numbers.

   function Between (Old, Now : Number_Vectors.Vector) return Hunk_Vectors.Vector;
   --  What to replace in Old to get Now, from the front to the back; empty if they are equal. All places count in the
   --  sequences as they were given, not as they are after the hunks before. Between two hunks there is always at least
   --  one element that stays. Beyond Max_Distance the result is one hunk: all but the equal elements at both ends.

end Differences;
