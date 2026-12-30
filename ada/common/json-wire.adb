--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Unchecked_Conversion;
with Interfaces;

package body JSON.Wire with SPARK_Mode => Off is

   function To_Bits is new Ada.Unchecked_Conversion (Number, Interfaces.Unsigned_64);
   function To_Number is new Ada.Unchecked_Conversion (Interfaces.Unsigned_64, Number);

   function Read (Data : String) return Value is

      Next : Positive := 1;

      procedure Fail (Why : String; Place : Positive) with No_Return is
      begin
         raise Format_Error with Why & " at" & Natural'Image (Place - 1);
      end Fail;

      --  Places are those of the item: its first byte.
      function Item return CBOR.Item is
         Start : constant Positive := Next;
         Fault : CBOR.Faults;
      begin
         return X : CBOR.Item do
            CBOR.Read (Data, Next, X, Fault);
            case Fault is
               when CBOR.None             => null;
               when CBOR.Ends_Early       => Fail ("data ends early", Start);
               when CBOR.Not_Used_Here    => Fail ("unexpected kind of data", Start);
               when CBOR.Not_Shortest     => Fail ("length or number not in its shortest form", Start);
               when CBOR.Number_Too_Large => Fail ("integer too large", Start);
               when CBOR.Not_A_Double     => Fail ("not finite, or an integer sent as a double", Start);
               when CBOR.Not_UTF_8        => Fail ("text that is not UTF-8", Start);
            end case;
         end return;
      end Item;

      --  Room for the elements that are announced. Not for more than a few: all levels may announce many.
      function Expected (X : CBOR.Item) return Ada.Containers.Count_Type is
        (Ada.Containers.Count_Type (Natural'Min (X.Count, 1000)));

      function Any (Depth : Natural) return Value is
         Start : constant Positive := Next;
         X     : constant CBOR.Item := Item;
      begin
         if Depth > Max_Depth then
            Fail ("nested too deeply", Start);
         end if;
         case X.Kind is
            when CBOR.Null_Item    => return Null_Value;
            when CBOR.Boolean_Item => return +X.Flag;
            when CBOR.Integer_Item => return To_Value (Number (X.Number));
            when CBOR.Double_Item  => return To_Value (To_Number (X.Bits));
            when CBOR.Text_Item    => return +Data (X.First .. X.Last);
            when CBOR.Array_Item =>
               return R : constant Value := New_Array do
                  R.Ref.Items.Reserve_Capacity (Expected (X));
                  for I in 1 .. X.Count loop
                     R.Ref.Items.Append (Any (Depth + 1));
                  end loop;
               end return;
            when CBOR.Map_Item =>
               return R : constant Value := New_Object do
                  R.Ref.Items.Reserve_Capacity (Expected (X));
                  R.Ref.Names.Reserve_Capacity (Expected (X));
                  for I in 1 .. X.Count loop
                     declare
                        Name_At : constant Positive := Next;
                        Name    : constant CBOR.Item := Item;
                     begin
                        if Name.Kind not in CBOR.Text_Item then
                           Fail ("a name that is no text", Name_At);
                        elsif R.Has (Data (Name.First .. Name.Last)) then
                           Fail ("a name for the second time", Name_At);
                        end if;
                        Add_Name (R.Ref.all, Data (Name.First .. Name.Last));
                        R.Ref.Items.Append (Any (Depth + 1));
                     end;
                  end loop;
               end return;
         end case;
      end Any;

   begin
      if Data'Length > CBOR.Max_Size then
         raise Format_Error with "more data than one call can have";
      end if;
      return R : constant Value := Any (0) do
         if Next <= Data'Last then
            Fail ("data after the value", Next);
         end if;
      end return;
   end Read;

   procedure Write (Into : in out CBOR.Buffer; V : Value) is

      --  Before each item; before a text once more, with its length
      procedure Need_Room (Text : Natural := 0) is
      begin
         if not CBOR.Has_Room (Into, Text) then
            raise Format_Error with "more data than one call can have";
         end if;
      end Need_Room;

      --  Called with the text where it is. A long one copied to an object would not fit on the stack.
      procedure Put_Text (S : String) is
      begin
         Need_Room (S'Length);
         CBOR.Put (Into, S);
      end Put_Text;

      procedure Put (V : Value; Depth : Natural) is
      begin
         if Depth > Max_Depth then
            raise Format_Error with "nested too deeply";
         end if;
         Need_Room;
         case V.Kind is
            when Null_Kind    => CBOR.Put_Null (Into);
            when Boolean_Kind => CBOR.Put (Into, V.Ref.B);
            when Number_Kind  =>
               if abs V.Ref.N <= Number (CBOR.Max_Integer) and then V.Ref.N = Number'Truncation (V.Ref.N) then
                  CBOR.Put (Into, CBOR.Whole_Number (V.Ref.N));
               elsif CBOR.Is_Double (To_Bits (V.Ref.N)) then
                  CBOR.Put_Double (Into, To_Bits (V.Ref.N));
               else
                  raise Format_Error with "a number that is not finite";
               end if;
            when String_Kind =>
               Put_Text (V.Ref.S.all);
            when Array_Kind =>
               CBOR.Put_Array (Into, V.Length);
               for E of V.Ref.Items loop
                  Put (E, Depth + 1);
               end loop;
            when Object_Kind =>
               CBOR.Put_Map (Into, V.Length);
               for I in 1 .. V.Length loop
                  Put_Text (Name_At (V.Ref.all, I).all);
                  Put (V.Ref.Items (I), Depth + 1);
               end loop;
         end case;
      end Put;

   begin
      Put (V, 0);
   end Write;

   function Size (V : Value) return Natural is
      B : CBOR.Buffer;
   begin
      Write (B, V);
      return N : constant Natural := B.Length do
         CBOR.Clear (B);
      end return;
   exception
      when others =>
         CBOR.Clear (B);
         raise;
   end Size;

end JSON.Wire;
