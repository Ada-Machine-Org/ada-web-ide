--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  A list that grows and is emptied without giving its memory back, so that a list used again for every call soon
--  allocates nothing any more. The units of this folder keep their tokens, items, symbols and answers in instances
--  of it.
--
--  The elements are Data (0 .. Count - 1). Units outside SPARK read and change Data directly, and shrink a list by
--  writing Count. What stands behind Count has no meaning, but is always a value of Element.
--  Append may move the elements: whoever holds a renaming or an address of one must not use it afterwards.
--
--  SPARK: a generic is proved in its instances. Those within Tokens, Syntax, Paragraphs and Text_Edits are proved, so
--  the body has no run-time error there and keeps its postconditions. The body runs without checks in all instances,
--  also those of units that are not proved. For them only the preconditions are checked, at run time. Whoever writes
--  Count or Data has to leave a list that is valid (Is_Valid). Not covered: that there is memory enough; Append raises
--  Storage_Error if not.
generic
   type Element is private;
package Growing with SPARK_Mode is

   pragma Assertion_Policy (Pre => Check);  --  the body has no run-time checks, and not every caller is proved

   pragma Unevaluated_Use_Of_Old (Allow);

   type Elements is array (Natural range <>) of aliased Element;
   type Elements_Access is access Elements;

   type List is limited record
      Data  : Elements_Access;  --  null until something is appended
      Count : Natural := 0;
   end record;

   Max_Count : constant := 2**30 - 1;  --  so that the room can be doubled

   --  Count fits the room there is. Every operation needs this and keeps it; a list that was only declared has it.
   function Is_Valid (L : List) return Boolean is
     (if L.Data = null then L.Count = 0 else L.Data'First = 0 and then L.Count - 1 <= L.Data'Last)
     with Inline;

   --  L.Data (I) exists, whatever was done to L
   function Has (L : List; I : Integer) return Boolean is
     (I < L.Count and then L.Data /= null and then I in L.Data'Range)
     with Inline;

   --  The elements, for contracts only
   function Model (L : List) return Elements is (if L.Data = null then [] else L.Data (0 .. L.Count - 1))
     with Ghost, Pre => Is_Valid (L);

   --  E may be an element of L.
   procedure Append (L : in out List; E : Element)
   with
     Inline,
     Always_Terminates,
     Pre  => Is_Valid (L) and then L.Count < Max_Count,
     Post =>
       Is_Valid (L)
         and then L.Count = L.Count'Old + 1
         and then L.Data (L.Count - 1) = E
         and then (for all I in 0 .. L.Count - 2 => L.Data (I) = Model (L)'Old (I));

   --  Empties L and keeps its memory for the next elements
   procedure Clear (L : in out List)
   with Inline, Always_Terminates, Pre => Is_Valid (L), Post => Is_Valid (L) and then L.Count = 0;

   --  Gives its memory back. L is empty then and can be used again. What elements point to is not freed.
   procedure Free (L : in out List)
   with Always_Terminates, Post => L.Data = null and then L.Count = 0;

end Growing;
