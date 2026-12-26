--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Unchecked_Deallocation;

package body JSON with SPARK_Mode => Off is

   procedure Free is new Ada.Unchecked_Deallocation (Node, Node_Access);
   procedure Free is new Ada.Unchecked_Deallocation (String, String_Access);

   overriding procedure Adjust (V : in out Value) is
   begin
      if V.Ref /= null then
         V.Ref.Count := V.Ref.Count + 1;
      end if;
   end Adjust;

   --  The language allows Finalize to be called more than once for an object. Ref is cleared first, so the second call
   --  finds nothing to do. Freeing an array or object finalizes its Items, which counts their nodes down in turn.
   overriding procedure Finalize (V : in out Value) is
      Old : Node_Access := V.Ref;
   begin
      V.Ref := null;
      if Old /= null then
         Old.Count := Old.Count - 1;
         if Old.Count = 0 then
            if Old.Kind = String_Kind then
               Free (Old.S);
            end if;
            Free (Old);
         end if;
      end if;
   end Finalize;

   --  A new node has Count = 1, which stands for the value made here
   function Made (N : Node_Access) return Value is (Ada.Finalization.Controlled with Ref => N);

   function Null_Value return Value is (Made (null));
   function "+" (S : String) return Value is (Made (new Node'(String_Kind, 1, new String'(S))));
   function "+" (B : Boolean) return Value is (Made (new Node'(Boolean_Kind, 1, B)));
   function "+" (I : Integer) return Value is (Made (new Node'(Number_Kind, 1, Number (I))));
   function To_Value (N : Number) return Value is (Made (new Node'(Number_Kind, 1, N)));
   function New_Array return Value is (Made (new Node (Array_Kind)));
   function New_Object return Value is (Made (new Node (Object_Kind)));

   function Kind (V : Value) return Kinds is (if V.Ref = null then Null_Kind else V.Ref.Kind);

   procedure Need (V : Value; K : Kinds) is
   begin
      if V.Kind /= K then
         raise Format_Error with "expected " & K'Image & ", found " & V.Kind'Image;
      end if;
   end Need;

   function Same (V, Other : Value) return Boolean is
     (V.Ref = Other.Ref
      or else
        (V.Kind = Other.Kind
         and then
           (case V.Kind is
              when Null_Kind    => True,
              when Boolean_Kind => V.Ref.B = Other.Ref.B,
              when Number_Kind  => V.Ref.N = Other.Ref.N,
              when String_Kind  => V.Ref.S.all = Other.Ref.S.all,
              when Array_Kind | Object_Kind =>
                V.Length = Other.Length
                and then
                  (for all I in 1 .. V.Length =>
                     (V.Kind = Array_Kind or else V.Name (I) = Other.Name (I))
                     and then Same (V.Item (I), Other.Item (I))))));

   function Str (V : Value) return String is
   begin
      Need (V, String_Kind);
      return S : constant String (1 .. V.Ref.S'Length) := V.Ref.S.all;
   end Str;

   function Num (V : Value) return Number is
   begin
      Need (V, Number_Kind);
      return V.Ref.N;
   end Num;

   function Int (V : Value) return Integer is
      N : constant Number := V.Num;
   begin
      if N /= Number'Truncation (N) or else N not in -2_147_483_648.0 .. 2_147_483_647.0 then
         raise Format_Error with "expected an integer";
      end if;
      return Integer (N);
   end Int;

   function Bool (V : Value) return Boolean is
   begin
      Need (V, Boolean_Kind);
      return V.Ref.B;
   end Bool;

   function Length (V : Value) return Natural is
     (if V.Kind in Array_Kind | Object_Kind then Natural (V.Ref.Items.Length) else 0);

   function Item (V : Value; Index : Positive) return Value is
   begin
      if Index > V.Length then
         raise Format_Error with "no element" & Index'Image;
      end if;
      return V.Ref.Items (Index);
   end Item;

   procedure Append (V : Value; Element : Value) is
   begin
      Need (V, Array_Kind);
      V.Ref.Items.Append (Element);
   end Append;

   --  Where the member with this name is, or 0 if there is none or V is no object
   function Place (V : Value; Name : String) return Natural is
   begin
      if V.Kind = Object_Kind then
         for I in 1 .. V.Length loop
            if V.Ref.Names (I) = Name then
               return I;
            end if;
         end loop;
      end if;
      return 0;
   end Place;

   function Has (V : Value; Name : String) return Boolean is (Place (V, Name) > 0);

   function Get (V : Value; Name : String) return Value is
      I : constant Natural := Place (V, Name);
   begin
      return (if I = 0 then Null_Value else V.Item (I));
   end Get;

   function Str (V : Value; Name : String; Default : String := "") return String is
      E : constant Value := V.Get (Name);
   begin
      return (if E.Is_Null then Default else E.Str);
   end Str;

   function Int (V : Value; Name : String; Default : Integer := 0) return Integer is
      E : constant Value := V.Get (Name);
   begin
      return (if E.Is_Null then Default else E.Int);
   end Int;

   function Bool (V : Value; Name : String; Default : Boolean := False) return Boolean is
      E : constant Value := V.Get (Name);
   begin
      return (if E.Is_Null then Default else E.Bool);
   end Bool;

   function Name (V : Value; Index : Positive) return String is
   begin
      Need (V, Object_Kind);
      return V.Ref.Names (Index);
   end Name;

   procedure Set (V : Value; Name : String; Element : Value) is
      I : constant Natural := Place (V, Name);
   begin
      Need (V, Object_Kind);
      if I > 0 then
         V.Ref.Items.Replace_Element (I, Element);
      else
         V.Ref.Names.Append (Name);
         V.Ref.Items.Append (Element);
      end if;
   end Set;

   procedure Set (V : Value; Name : String; Element : String) is
   begin
      V.Set (Name, Value'(+Element));
   end Set;

   procedure Set (V : Value; Name : String; Element : Integer) is
   begin
      V.Set (Name, Value'(+Element));
   end Set;

   procedure Set (V : Value; Name : String; Element : Boolean) is
   begin
      V.Set (Name, Value'(+Element));
   end Set;

end JSON;
