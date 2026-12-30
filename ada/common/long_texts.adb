--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

package body Long_Texts is

   function "&" (Left, Right : String) return String is
   begin
      return R : String (1 .. Left'Length + Right'Length) do
         R (1 .. Left'Length) := Left;
         R (Left'Length + 1 .. R'Last) := Right;
      end return;
   end "&";

   function "&" (Left : String; Right : Character) return String is
   begin
      return R : String (1 .. Left'Length + 1) do
         R (1 .. Left'Length) := Left;
         R (R'Last) := Right;
      end return;
   end "&";

   function "&" (Left : Character; Right : String) return String is
   begin
      return R : String (1 .. Right'Length + 1) do
         R (1) := Left;
         R (2 .. R'Last) := Right;
      end return;
   end "&";

   function Choice (Condition : Boolean; Yes, No : String) return String is
   begin
      if Condition then
         return Yes;
      else
         return No;
      end if;
   end Choice;

end Long_Texts;
