--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Vectors;
with Ada.Finalization;

--  The values of JSON: what the page and the Ada modules exchange. The handlers of all modules read their arguments
--  and build their answers with this package. JSON.Wire is the form in which Bridge passes them, CBOR; JSON.Files
--  reads and writes JSON text.
--
--  Text is UTF-8 in ordinary Strings. That of arguments is valid; what a module makes itself is not checked.
--
--  Values are references with a count: copying one is cheap, and both names mean the same value. So Append and Set
--  take V as "in" and still change it, for everyone who holds it. An array or object must not be put into itself,
--  directly or through others: writing it would fail, and its memory would never be given back.
--  The counts are not protected against use by several tasks.
package JSON with SPARK_Mode => Off is

   type Kinds is (Null_Kind, Boolean_Kind, Number_Kind, String_Kind, Array_Kind, Object_Kind);

   type Value is tagged private;                --  null by default
   type Number is new Long_Float;

   Format_Error : exception;                    --  data that is malformed, or a value of another kind than asked for

   --  Values may be nested this deep when they are read or sent: an array in an array is one level deep. Reading and
   --  writing call themselves for each level, and tools/build-ada.sh gives a module a stack of 1 MB.
   Max_Depth : constant := 200;

   function Null_Value return Value;
   function "+" (S : String) return Value;
   function "+" (B : Boolean) return Value;
   function "+" (I : Integer) return Value;

   --  N must be finite: JSON has no infinity and no NaN. JSON.Wire refuses them, JSON.Files does not check.
   function To_Value (N : Number) return Value;

   --  An empty one, not shared with any other value
   function New_Array return Value;
   function New_Object return Value;

   function Kind (V : Value) return Kinds;
   function Is_Null (V : Value) return Boolean is (V.Kind = Null_Kind);

   --  Both have the same content. Members of objects must also have the same order.
   function Same (V, Other : Value) return Boolean;

   --  The content of a value. Format_Error if it is of another kind; null is another kind too.

   --  The bounds begin at 1.
   function Str (V : Value) return String;

   --  Format_Error also if the number has a fraction or does not fit into an Integer
   function Int (V : Value) return Integer;

   function Num (V : Value) return Number;
   function Bool (V : Value) return Boolean;

   --  Arrays, from 1 on

   --  The length of an array, also the number of members of an object; 0 for every other kind
   function Length (V : Value) return Natural;

   --  The element of an array, or the value of a member of an object. Format_Error if Index > V.Length.
   function Item (V : Value; Index : Positive) return Value;

   --  Format_Error if V is no array
   procedure Append (V : Value; Element : Value);

   --  Objects keep the order in which members were added. Finding one by name takes few steps also among very many,
   --  whatever their names are: they may come from somebody else.

   --  True also if the member is there and null; False if V is no object
   function Has (V : Value; Name : String) return Boolean;

   --  Null if there is none. Also null if V is no object, so arguments that were left out read like an empty object.
   function Get (V : Value; Name : String) return Value;

   --  The content of a member. Default stands for one that is missing or null, not for one of a wrong kind:
   --  that raises Format_Error.
   function Str (V : Value; Name : String; Default : String := "") return String;
   function Int (V : Value; Name : String; Default : Integer := 0) return Integer;
   function Bool (V : Value; Name : String; Default : Boolean := False) return Boolean;

   --  Name of the member at this place, whose value is Item. Format_Error if V is no object, Constraint_Error if
   --  Index > V.Length.
   function Name (V : Value; Index : Positive) return String;

   --  Set replaces the value of a member, which keeps its place, or adds the member at the end.
   --  Format_Error if V is no object.
   procedure Set (V : Value; Name : String; Element : Value);
   procedure Set (V : Value; Name : String; Element : String);
   procedure Set (V : Value; Name : String; Element : Integer);
   procedure Set (V : Value; Name : String; Element : Boolean);

private

   type Node;
   type Node_Access is access Node;

   --  Ref = null is the JSON value null, so no Null_Kind node is ever made.
   type Value is new Ada.Finalization.Controlled with record
      Ref : Node_Access;
   end record;
   overriding procedure Adjust (V : in out Value);
   overriding procedure Finalize (V : in out Value);

   package Value_Vectors is new Ada.Containers.Vectors (Positive, Value);
   type String_Access is access String;

   --  The name of a member of an object. The members of an object with more than Few of them form a tree by their names:
   --  Left and Right are the places of members with smaller and greater names, 0 for none. Level keeps the tree flat.
   Few : constant := 32;
   type Member is record
      Name        : String_Access;
      Left, Right : Natural := 0;
      Level       : Positive := 1;
   end record;
   package Member_Vectors is new Ada.Containers.Vectors (Positive, Member);

   --  Count is the number of Values whose Ref is this node; the last one that goes frees it.
   --  Items holds the elements of an array or the values of an object. Names has the names of an object at the same
   --  places, and is empty for an array. Root is the top of their tree, or 0 if there is none.
   type Node (Kind : Kinds) is record
      Count : Natural := 1;
      case Kind is
         when Null_Kind    => null;
         when Boolean_Kind => B : Boolean;
         when Number_Kind  => N : Number;
         when String_Kind  => S : String_Access;
         when Array_Kind | Object_Kind =>
            Items : Value_Vectors.Vector;
            Names : Member_Vectors.Vector;
            Root  : Natural := 0;
      end case;
   end record;

   --  The name of the member at a place
   function Name_At (N : Node; Place : Positive) return String_Access is (N.Names.Element (Place).Name) with Inline;

   --  Adds the name of a new member at the end of an object. There must be none with this name. The caller appends the
   --  value to Items.
   procedure Add_Name (N : in out Node; Name : String);

end JSON;
