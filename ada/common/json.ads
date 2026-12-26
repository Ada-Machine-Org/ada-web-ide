--  SPDX-License-Identifier: AGPL-3.0-or-later

with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Finalization;

package JSON with SPARK_Mode => Off is
   --  JSON values (RFC 8259): the language between the page and the Ada modules. Bridge parses the arguments of a call
   --  and writes its answer with this package; the handlers of all modules read and build their values with it.
   --
   --  Text is UTF-8 in ordinary Strings; whether it is valid UTF-8 is not checked.
   --
   --  Values are references with a count: copying one is cheap, and both names mean the same value. So Append and Set
   --  take V as "in" and still change it, for everyone who holds it. An array or object must not be put into itself,
   --  directly or through others: Image would not end, and its memory would never be given back.
   --  The counts are not protected against use by several tasks.

   type Kinds is (Null_Kind, Boolean_Kind, Number_Kind, String_Kind, Array_Kind, Object_Kind);

   type Value is tagged private;                --  null by default
   type Number is new Long_Float;

   Format_Error : exception;                    --  text that is not JSON, or a value of another kind than asked for

   function Parse (Text : String) return Value;
   --  The value that Text describes, with nothing but blank space around it.
   --  If an object has a name twice, the last value counts. Half a surrogate pair (\ud800) becomes U+FFFD,
   --  whatever follows it.
   --  Numbers are read a little more freely than the RFC allows, for example "01" and "1.".
   --  Format_Error: Text is not JSON, a number is too large, or values are nested too deeply (Max_Depth in the body).
   --  The message ends with the place, in bytes from 0 on.

   function Image (V : Value) return String;
   --  V as JSON on one line, without blanks. Integers below 9.0E15 are written in full, other numbers with an exponent
   --  and 15 to 17 significant digits, as many as it takes to read the same number back.

   function Null_Value return Value;
   function "+" (S : String) return Value;
   function "+" (B : Boolean) return Value;
   function "+" (I : Integer) return Value;
   function To_Value (N : Number) return Value;
   --  N must be finite: JSON has no infinity and no NaN, and Image does not check.

   function New_Array return Value;
   function New_Object return Value;
   --  An empty one, not shared with any other value

   function Kind (V : Value) return Kinds;
   function Is_Null (V : Value) return Boolean is (V.Kind = Null_Kind);

   --  The content of a value. Format_Error if it is of another kind; null is another kind too.

   function Str (V : Value) return String;
   --  The bounds begin at 1.

   function Int (V : Value) return Integer;
   --  Format_Error also if the number has a fraction or does not fit into an Integer

   function Num (V : Value) return Number;
   function Bool (V : Value) return Boolean;

   --  Arrays, from 1 on

   function Length (V : Value) return Natural;                      --  also the number of members of an object
   --  0 for every other kind

   function Item (V : Value; Index : Positive) return Value;
   --  The element of an array, or the value of a member of an object. Format_Error if Index > V.Length.

   procedure Append (V : Value; Element : Value);
   --  Format_Error if V is no array

   --  Objects keep the order in which members were added. Finding one by name looks at them one after the other, so
   --  objects are meant for few members.

   function Has (V : Value; Name : String) return Boolean;
   --  True also if the member is there and null; False if V is no object

   function Get (V : Value; Name : String) return Value;            --  null if there is none
   --  Also null if V is no object, so arguments that were left out read like an empty object.

   --  The content of a member. Default stands for one that is missing or null, not for one of a wrong kind:
   --  that raises Format_Error.

   function Str (V : Value; Name : String; Default : String := "") return String;
   function Int (V : Value; Name : String; Default : Integer := 0) return Integer;
   function Bool (V : Value; Name : String; Default : Boolean := False) return Boolean;

   function Name (V : Value; Index : Positive) return String;       --  of the member at this place, whose value is Item
   --  Format_Error if V is no object, Constraint_Error if Index > V.Length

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
   package Name_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   type String_Access is access String;

   --  Count is the number of Values whose Ref is this node; the last one that goes frees it.
   --  Items holds the elements of an array or the values of an object. Names has the names of an object at the same
   --  places, and is empty for an array.
   type Node (Kind : Kinds) is record
      Count : Natural := 1;
      case Kind is
         when Null_Kind    => null;
         when Boolean_Kind => B : Boolean;
         when Number_Kind  => N : Number;
         when String_Kind  => S : String_Access;
         when Array_Kind | Object_Kind =>
            Items : Value_Vectors.Vector;
            Names : Name_Vectors.Vector;
      end case;
   end record;

end JSON;
