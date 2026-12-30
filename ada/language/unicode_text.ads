--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

--  UTF-8 text as JavaScript sees it: how many UTF-16 units it has, what counts as white space, and its lower case.
--  Tokens and Layout use it for positions and comments, Syntax, Units and Worlds to compare names.
--
--  Page and module have to agree on these answers: positions go to the page as indexes into JavaScript strings, and
--  the page makes names lower case with toLowerCase. So Lower does what String.prototype.toLowerCase of ECMAScript
--  does: the full, language-independent mapping of the Unicode Standard, section 3.13, with SpecialCasing.txt. The
--  data are in Unicode_Tables, which tools/build-unicode.mjs writes with the JavaScript engine it runs on.
--
--  Texts may hold any bytes, also invalid UTF-8.
--
--  SPARK: proved are the absence of run-time errors and the postconditions, for all arguments that meet the
--  preconditions. That the answers agree with JavaScript is not proved but tested, in test/language.test.mjs. The
--  preconditions are checked at run time as well.
package Unicode_Text with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   --  UTF-16 units that begin with this byte. The sum over the bytes of a well-formed character is its number of UTF-16
   --  units: continuation bytes count 0, and characters of four bytes are surrogate pairs in UTF-16.
   function Units (C : Character) return Natural is
     (case Character'Pos (C) is when 16#80# .. 16#BF# => 0, when 16#F0# .. 16#FF# => 2, when others => 1);

   --  The length of S in UTF-16 units
   function Units (S : String) return Natural
   with Pre => S'Length <= Natural'Last / 2, Post => Units'Result <= 2 * S'Length;

   --  White space is what \s matches in JavaScript: tab to carriage return, blank, U+00A0, U+1680, U+2000 .. U+200A,
   --  U+2028, U+2029, U+202F, U+205F, U+3000 and U+FEFF. Each is a single UTF-16 unit. The functions look at one
   --  character; for a run of white space they are called again.
   --  Space_At: bytes of the white space that starts at I, or 0. Space_Before: bytes of the white space that ends
   --  before I, or 0.
   function Space_At (S : String; I : Integer) return Natural
   with
     Pre  => I >= S'First,
     Post =>
       Space_At'Result <= 3
       and then (if Space_At'Result > 0 then I <= S'Last and then Space_At'Result - 1 <= S'Last - I);
   function Space_Before (S : String; I : Integer) return Natural
   with
     Pre  => I <= S'Last or else I - 1 <= S'Last,
     Post =>
       Space_Before'Result <= 3
       and then (if Space_Before'Result > 0 then I > S'First and then Space_Before'Result <= I - S'First);

   --  S in lower case, with bounds that begin at 1. The length in bytes can differ from that of S. A byte that belongs
   --  to no well-formed character stays as it is.
   function Lower (S : String) return String
   with Pre => S'Length <= Natural'Last / 4;  --  no character becomes longer than four bytes

end Unicode_Text;
