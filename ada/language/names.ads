--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  Every spelling has one number, so that names are compared, hashed and stored as numbers. Units gives them to the
--  tokens of a text; Worlds looks names up by them and takes expanded names like A.B.C apart.
--
--  Numbers stay valid for as long as the module lives: no spelling is ever forgotten, whatever text it came from.
--  Case counts here. Ada names have to be brought to lower case first (Unicode_Text.Lower), which Units does.
package Names is

   --  Only numbers that Name_Of, Parent, Child or First_Part returned may be used.
   type Name is range 0 .. 2**31 - 1;

   --  The number of the empty string, and the answer where there is no name
   Nameless : constant Name := 0;

   --  The spelling as it is
   function Name_Of (S : String) return Name;

   --  The bounds begin at 1
   function Image (N : Name) return String;

   --  Does N start with Parent and a dot? At any depth, so A.B.C is below A. False for equal names and if one of them
   --  is Nameless.
   function Is_Below (N, Parent : Name) return Boolean;

   --  A.B of A.B.C, Nameless of A
   function Parent (N : Name) return Name;

   --  N.Simple. Neither may be Nameless: the dot is put between them in any case.
   function Child (N, Simple : Name) return Name;

   --  A of A.B.C
   function First_Part (N : Name) return Name;

end Names;
