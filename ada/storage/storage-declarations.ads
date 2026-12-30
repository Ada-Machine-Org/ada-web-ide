--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;

--  Cuts an Ada source into its declarations, so that two versions can be compared by name instead of by place.
--  Used by Storage.Merges only. It needs no parser: tokens and the nesting of "is", "begin", "record" and "end" suffice
--  to find where a declaration ends, and a text that does not fit is refused instead of being cut in a wrong place.
package Storage.Declarations is

   --  Text (First .. Last), whole lines. Comments and blank lines before a declaration belong to its part, and so does
   --  the rest of its last line. Keys are in lower case, unique within one text, and made of the words up to where a
   --  change is likely: of a subprogram the whole profile, so that overloads differ; of a type or package the name; of
   --  an object what stands before ":". "private: " precedes those of the private part, and a number follows where the
   --  same key comes again. For example:
   --
   --     with Interfaces;          "with interfaces"
   --     package P is              "head"
   --        type T;                "type t"
   --        type T is (A, B);      "type t 2"
   --     private                   "private"
   --        X : T;                 "private: x"
   --     end P;                    "private: end p"
   type Part is record
      First : Positive;
      Last  : Natural;
      Key   : Unbounded_String;       --  what identifies it in another version of the same text
      Name  : Unbounded_String;       --  for people
   end record;

   package Part_Vectors is new Ada.Containers.Vectors (Positive, Part);

   --  Known is False if the text does not have the shape of a unit; then it can only be compared by lines, and Parts
   --  must not be used. Otherwise Parts cover the text without a gap, each from the start of a line: context clauses,
   --  the head of the unit, "private", each declaration directly inside it and its "end". Everything from the
   --  unit's "begin" to its "end" is one part, and so are comments behind it. Declarations that share a line are one
   --  part.
   --  A text without any token, empty or only comments, is not Known.
   procedure Cut (Text : String; Parts : out Part_Vectors.Vector; Known : out Boolean);

end Storage.Declarations;
