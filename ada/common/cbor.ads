--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Deallocation;
with Interfaces;

--  CBOR (RFC 8949), the binary form in which values pass between the page and the Ada modules: its single items, read
--  and written one after the other. JSON.Wire makes values of them; src/core/cbor.js is the other half.
--
--  Only a part of CBOR is used, in which every value has exactly one form:
--     integers         from -(2 ** 53 - 1) to 2 ** 53 - 1, in the shortest form
--     doubles          always 64 bits; not NaN, not infinite, and not a number that is one of the integers above, so
--                      -0.0 is sent as 0
--     texts            valid UTF-8, so without halves of surrogate pairs
--     arrays, maps     with their length before them, in the shortest form. The names of a map are texts. They keep
--                      the order of the object, where the deterministic encoding of the RFC would sort them.
--     false, true, null
--  Everything else is refused: byte strings, tags, lengths left open, other simple values, shorter floating-point
--  numbers. Bytes pass beside the value, see Bridge.
--
--  SPARK: proved, so for any Data the body has no run-time error, Read always moves on, and what it says about places
--  and counts lies within Data. The body runs without checks; the preconditions are checked at run time, because
--  JSON.Wire and Bridge are not proved. Not covered: that there is memory enough for a Buffer.
package CBOR with SPARK_Mode is

   --  The body has no run-time checks, and its callers are not proved.
   pragma Assertion_Policy (Pre => Check);
   pragma Unevaluated_Use_Of_Old (Allow);

   use type Interfaces.Unsigned_64;

   --  Bytes in one value with all that is in it
   Max_Size : constant := 2**28;

   --  The integers that a double of JavaScript holds exactly, and its neighbours not
   Max_Integer : constant := 2**53 - 1;
   subtype Whole_Number is Long_Long_Integer range -Max_Integer .. Max_Integer;

   --  True if a double with these bits is sent as one: it is finite and not a Whole_Number.
   function Is_Double (Bits : Interfaces.Unsigned_64) return Boolean;

   -------------
   -- Reading --
   -------------

   type Kinds is (Null_Item, Boolean_Item, Integer_Item, Double_Item, Text_Item, Array_Item, Map_Item);

   --  Only what belongs to Kind has a meaning.
   type Item is record
      Kind   : Kinds := Null_Item;
      Flag   : Boolean := False;                --  of Boolean_Item
      Number : Whole_Number := 0;               --  of Integer_Item
      Bits   : Interfaces.Unsigned_64 := 0;     --  of Double_Item
      First  : Positive := 1;                   --  Data (First .. Last) is the text of Text_Item
      Last   : Natural := 0;
      Count  : Natural := 0;                    --  of the elements, or of the pairs of name and value, that follow
   end record;

   type Faults is
     (None, Ends_Early, Not_Used_Here, Not_Shortest, Number_Too_Large, Not_A_Double, Not_UTF_8);

   --  The item that begins at Next, which is then the place behind it. The elements of an array or a map are items of
   --  their own and follow. With a Fault, Found is null and Next has no meaning.
   --  Count is never larger than the bytes left, so a few bytes cannot ask for much memory.
   procedure Read (Data : String; Next : in out Positive; Found : out Item; Fault : out Faults)
   with
     Always_Terminates,
     Pre  => Data'First = 1 and then Data'Last <= Max_Size and then Next <= Data'Last + 1,
     Post =>
       Next <= Data'Last + 1
         and then (if Fault = None then Next > Next'Old)
         and then (if Found.Kind = Text_Item then Found.Last <= Data'Last and then Found.First <= Found.Last + 1)
         and then Found.Count <= Data'Last + 1 - Next
         and then (if Found.Kind = Map_Item then Found.Count <= (Data'Last + 1 - Next) / 2);

   -------------
   -- Writing --
   -------------

   type Text_Access is access String;

   --  What has been written is Data (1 .. Length). A new one is empty.
   type Buffer is limited record
      Data   : Text_Access;
      Length : Natural := 0;
   end record;

   --  Every operation needs this and keeps it.
   function Is_Valid (B : Buffer) return Boolean is
     (B.Length <= Max_Size
      and then (if B.Data = null then B.Length = 0 else B.Data'First = 1 and then B.Length <= B.Data'Last))
   with Inline;

   --  The most that an item takes, besides the bytes of a text
   Max_Head : constant := 9;

   --  There is room for an item, with a text of this length
   function Has_Room (B : Buffer; Text : Natural := 0) return Boolean is
     (B.Length <= Max_Size - Max_Head and then Text <= Max_Size - Max_Head - B.Length)
   with Inline;

   procedure Put_Null (B : in out Buffer)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B), Post => Is_Valid (B);

   procedure Put (B : in out Buffer; Flag : Boolean)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B), Post => Is_Valid (B);

   procedure Put (B : in out Buffer; Number : Whole_Number)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B), Post => Is_Valid (B);

   procedure Put_Double (B : in out Buffer; Bits : Interfaces.Unsigned_64)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B) and then Is_Double (Bits), Post => Is_Valid (B);

   --  Whether Text is valid UTF-8 is not checked; the page replaces what is not by U+FFFD.
   procedure Put (B : in out Buffer; Text : String)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B, Text'Length), Post => Is_Valid (B);

   --  Count elements, or pairs of a name and a value, have to follow.
   procedure Put_Array (B : in out Buffer; Count : Natural)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B), Post => Is_Valid (B);
   procedure Put_Map (B : in out Buffer; Count : Natural)
   with Always_Terminates, Pre => Is_Valid (B) and then Has_Room (B), Post => Is_Valid (B);

   --  Empties B. Its memory stays for what is written next, unless that is more than Kept bytes.
   procedure Clear (B : in out Buffer; Kept : Natural := 0)
   with Always_Terminates, Pre => Is_Valid (B), Post => Is_Valid (B) and then B.Length = 0;

private

   procedure Free is new Ada.Unchecked_Deallocation (String, Text_Access);

end CBOR;
