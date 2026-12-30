--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Deallocation;

package body JSON with SPARK_Mode => Off is

   procedure Free is new Ada.Unchecked_Deallocation (Node, Node_Access);
   procedure Free is new Ada.Unchecked_Deallocation (String, String_Access);

   procedure Free_Name (Name : String_Access) is
      Old : String_Access := Name;
   begin
      Free (Old);
   end Free_Name;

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
            elsif Old.Kind = Object_Kind then
               for I in 1 .. Old.Names.Last_Index loop
                  Free_Name (Old.Names.Element (I).Name);
               end loop;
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
      I : Natural;
   begin
      if V.Kind /= Object_Kind then
         return 0;
      elsif V.Ref.Root = 0 then
         for I in 1 .. V.Length loop
            if Name_At (V.Ref.all, I).all = Name then
               return I;
            end if;
         end loop;
         return 0;
      end if;
      I := V.Ref.Root;
      while I > 0 loop
         declare
            M : constant Member := V.Ref.Names.Element (I);
         begin
            exit when M.Name.all = Name;
            I := (if Name < M.Name.all then M.Left else M.Right);
         end;
      end loop;
      return I;
   end Place;

   --  Puts the member at P into the tree of its object, an AA tree: a left child is one level lower than its parent, a
   --  right child at most as high, and the right child of that lower. So the depth is at most twice the logarithm of
   --  the size, whatever the names are.
   procedure Insert (N : in out Node; P : Positive) is

      Name : constant String_Access := Name_At (N, P);

      procedure Insert_Below (Top : in out Natural) is
         T, Other : Member;
         Next     : Positive;
      begin
         if Top = 0 then
            Top := P;
            return;
         end if;
         T := N.Names.Element (Top);
         if Name.all < T.Name.all then
            Insert_Below (T.Left);
         else
            Insert_Below (T.Right);
         end if;

         --  a left child as high as Top: it becomes the top, and Top its right child
         if T.Left > 0 and then N.Names.Element (T.Left).Level = T.Level then
            Next := T.Left;
            Other := N.Names.Element (Next);
            T.Left := Other.Right;
            Other.Right := Top;
            N.Names.Replace_Element (Top, T);
            Top := Next;
            T := Other;
         end if;

         --  two right children in a row as high as Top: the first becomes the top, one level higher
         if T.Right > 0 then
            Next := T.Right;
            Other := N.Names.Element (Next);
            if Other.Right > 0 and then N.Names.Element (Other.Right).Level = T.Level then
               T.Right := Other.Left;
               Other.Left := Top;
               Other.Level := T.Level + 1;
               N.Names.Replace_Element (Top, T);
               Top := Next;
               T := Other;
            end if;
         end if;
         N.Names.Replace_Element (Top, T);
      end Insert_Below;

   begin
      Insert_Below (N.Root);
   end Insert;

   procedure Add_Name (N : in out Node; Name : String) is
      Copy : constant String_Access := new String (1 .. Name'Length);
   begin
      Copy.all := Name;
      N.Names.Append (Member'(Name => Copy, others => <>));
      if N.Names.Last_Index > Few then
         for I in (if N.Root = 0 then 1 else N.Names.Last_Index) .. N.Names.Last_Index loop
            Insert (N, I);
         end loop;
      end if;
   end Add_Name;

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
      return Name_At (V.Ref.all, Index).all;
   end Name;

   procedure Set (V : Value; Name : String; Element : Value) is
      I : constant Natural := Place (V, Name);
   begin
      Need (V, Object_Kind);
      if I > 0 then
         V.Ref.Items.Replace_Element (I, Element);
      else
         Add_Name (V.Ref.all, Name);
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
