--  SPDX-License-Identifier: AGPL-3.0-or-later

--  A list that grows and is emptied without giving its memory back. Indexes start at 0,
--  as in the JavaScript version. Units outside SPARK read Data directly, and shrink a
--  list by writing Count.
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

   function Is_Valid (L : List) return Boolean is
     (if L.Data = null then L.Count = 0 else L.Data'First = 0 and then L.Count - 1 <= L.Data'Last)
     with Inline;

   function Has (L : List; I : Integer) return Boolean is  --  L.Data (I) exists, whatever was done to L
     (I < L.Count and then L.Data /= null and then I in L.Data'Range)
     with Inline;

   function Model (L : List) return Elements is (if L.Data = null then [] else L.Data (0 .. L.Count - 1))
     with Ghost, Pre => Is_Valid (L);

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

   procedure Clear (L : in out List)
   with Inline, Always_Terminates, Pre => Is_Valid (L), Post => Is_Valid (L) and then L.Count = 0;

   procedure Free (L : in out List)  --  gives its memory back
   with Always_Terminates, Post => L.Data = null and then L.Count = 0;

end Growing;
