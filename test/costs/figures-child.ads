--  SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception
pragma Ada_2012;

package Figures.Child is
   procedure Add (N : Integer);                       --  the same name as in the parent
   package By_Two is new Counters (2);
   package By_Three is new Counters (3);
   procedure Deep (N : Integer);
end Figures.Child;
