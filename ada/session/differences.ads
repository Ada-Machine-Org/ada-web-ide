--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The shortest way from one sequence to another, after Myers: "An O(ND) Difference Algorithm and Its Variations".

with Ada.Containers.Vectors;

package Differences is

   package Number_Vectors is new Ada.Containers.Vectors (Positive, Natural);

   type Hunk is record
      Old_First : Positive;                     --  what is replaced: Old_Count elements from here on
      Old_Count : Natural;
      New_First : Positive;
      New_Count : Natural;
   end record;
   package Hunk_Vectors is new Ada.Containers.Vectors (Positive, Hunk);

   Max_Distance : constant := 1_500;            --  sequences further apart are replaced where they differ, as a whole

   function Between (Old, Now : Number_Vectors.Vector) return Hunk_Vectors.Vector;

end Differences;
