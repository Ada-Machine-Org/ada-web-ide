--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Joining texts of any length. A module has a stack of 1 MB (tools/build-ada.sh), and one that runs over it cannot
--  be used any more. Without this package the result of "&" lies on that stack, and so does a constant that takes one
--  of two texts. The results of functions lie on the heap, in the secondary stack, so those of this package may be
--  as long as memory allows.
--
--  A package that joins texts from outside, such as names, declares near its beginning, as far as it needs them:
--     function "&" (Left, Right : String) return String renames Long_Texts."&";
--     function "&" (Left : String; Right : Character) return String renames Long_Texts."&";
--     function "&" (Left : Character; Right : String) return String renames Long_Texts."&";
--  A use clause is not enough: the operators of the language would still be taken.
--
--  What else lies on the stack: a variable or a changed copy whose size comes from a text, such as
--  String (1 .. S'Length). Declare it in "return R : String (1 .. S'Length) do", which makes it on the heap, or
--  use an Unbounded_String. test/long-texts.test.mjs calls the modules with texts of more than 1 MB.
package Long_Texts is

   --  The bounds of all results begin at 1.
   function "&" (Left, Right : String) return String;
   function "&" (Left : String; Right : Character) return String;
   function "&" (Left : Character; Right : String) return String;

   --  Yes if Condition is true, else No. Both are evaluated.
   function Choice (Condition : Boolean; Yes, No : String) return String;

   --  At most the first 100 characters: for 'Value of an enumeration type, which copies its text to the stack. What is
   --  longer is no value anyway.
   function Start (S : String) return String is (S (S'First .. Integer'Min (S'Last, S'First + 99)));

end Long_Texts;
