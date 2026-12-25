--  SPDX-License-Identifier: AGPL-3.0-or-later
--  JSON values: the language between the page and the Ada modules.
--  Text is UTF-8 in ordinary Strings. Values are references: copying one is cheap, and both names mean the same value.

with Ada.Containers.Indefinite_Vectors;
with Ada.Containers.Vectors;
with Ada.Finalization;

package JSON with SPARK_Mode => Off is

   type Kinds is (Null_Kind, Boolean_Kind, Number_Kind, String_Kind, Array_Kind, Object_Kind);

   type Value is tagged private;                --  null by default
   type Number is new Long_Float;

   Format_Error : exception;                    --  text that is not JSON, or a value of another kind than asked for

   function Parse (Text : String) return Value;
   function Image (V : Value) return String;

   function Null_Value return Value;
   function "+" (S : String) return Value;
   function "+" (B : Boolean) return Value;
   function "+" (I : Integer) return Value;
   function To_Value (N : Number) return Value;
   function New_Array return Value;
   function New_Object return Value;

   function Kind (V : Value) return Kinds;
   function Is_Null (V : Value) return Boolean is (V.Kind = Null_Kind);

   function Str (V : Value) return String;
   function Int (V : Value) return Integer;
   function Num (V : Value) return Number;
   function Bool (V : Value) return Boolean;

   --  Arrays, from 1 on
   function Length (V : Value) return Natural;                      --  also the number of members of an object
   function Item (V : Value; Index : Positive) return Value;
   procedure Append (V : Value; Element : Value);

   --  Objects keep the order in which members were added
   function Has (V : Value; Name : String) return Boolean;
   function Get (V : Value; Name : String) return Value;            --  null if there is none
   function Str (V : Value; Name : String; Default : String := "") return String;
   function Int (V : Value; Name : String; Default : Integer := 0) return Integer;
   function Bool (V : Value; Name : String; Default : Boolean := False) return Boolean;
   function Name (V : Value; Index : Positive) return String;       --  of the member at this place, whose value is Item
   procedure Set (V : Value; Name : String; Element : Value);
   procedure Set (V : Value; Name : String; Element : String);
   procedure Set (V : Value; Name : String; Element : Integer);
   procedure Set (V : Value; Name : String; Element : Boolean);

private

   type Node;
   type Node_Access is access Node;

   type Value is new Ada.Finalization.Controlled with record
      Ref : Node_Access;
   end record;
   overriding procedure Adjust (V : in out Value);
   overriding procedure Finalize (V : in out Value);

   package Value_Vectors is new Ada.Containers.Vectors (Positive, Value);
   package Name_Vectors is new Ada.Containers.Indefinite_Vectors (Positive, String);
   type String_Access is access String;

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
