--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded;
with Ada.Unchecked_Deallocation;
pragma Warnings (Off);                          --  internal to GNAT, but 'Image has only 15 digits
with System.Img_LFlt;
pragma Warnings (On);

package body JSON with SPARK_Mode => Off is

   use Ada.Strings.Unbounded;

   Max_Depth : constant := 200;                 --  deeper text is refused before the stack ends
   --  Any calls itself for each level. tools/build-ada.sh gives a module a stack of 1 MB.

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

   -----------
   -- Image --
   -----------

   Hex : constant String := "0123456789abcdef";

   --  S as a JSON string. Bytes from 16#80# on are parts of UTF-8 characters and stay as they are.
   procedure Quote (Into : in out Unbounded_String; S : String) is
      From : Positive := S'First;                                   --  what needs no change is copied in one piece
   begin
      Append (Into, '"');
      for I in S'Range loop
         if S (I) < ' ' or else S (I) in '"' | '\' then
            Append (Into, S (From .. I - 1));
            From := I + 1;
            case S (I) is
               when '"' | '\' => Append (Into, '\' & S (I));
               when ASCII.LF  => Append (Into, "\n");
               when ASCII.HT  => Append (Into, "\t");
               when others    =>
                  Append (Into, "\u00" & Hex (Character'Pos (S (I)) / 16 + 1) & Hex (Character'Pos (S (I)) mod 16 + 1));
            end case;
         end if;
      end loop;
      Append (Into, S (From .. S'Last) & '"');
   end Quote;

   --  Below 9.0E15 (a little less than 2 ** 53) a Long_Float holds every integer exactly, so those are written without
   --  exponent and fraction. 'Image puts a blank before what is not negative. For the others, 15 digits are often
   --  enough, as for 0.1; 17 always tell a Long_Float from its neighbours.
   function Image (N : Number) return String is
   begin
      if N = Number'Truncation (N) and then abs N < 9.0e15 then
         declare
            S : constant String := Long_Long_Integer (N)'Image;
         begin
            return (if S (S'First) = ' ' then S (S'First + 1 .. S'Last) else S);
         end;
      end if;
      declare
         S    : String (1 .. 24);                                   --  a sign, 17 digits, the point and the exponent
         Last : Natural;
      begin
         --  as many digits as it takes to read the same number back
         for After_Point in 14 .. 16 loop
            Last := 0;
            System.Img_LFlt.Set_Image_Long_Float (Long_Float (N), S, Last, Fore => 1, Aft => After_Point, Exp => 3);
            exit when Number'Value (S (1 .. Last)) = N;
         end loop;
         return S (1 .. Last);
      end;
   end Image;

   procedure Write (Into : in out Unbounded_String; V : Value) is
   begin
      case V.Kind is
         when Null_Kind    => Append (Into, "null");
         when Boolean_Kind => Append (Into, (if V.Ref.B then "true" else "false"));
         when Number_Kind  => Append (Into, Image (V.Ref.N));
         when String_Kind  => Quote (Into, V.Ref.S.all);
         when Array_Kind | Object_Kind =>
            Append (Into, (if V.Kind = Array_Kind then '[' else '{'));
            for I in 1 .. V.Length loop
               if I > 1 then
                  Append (Into, ',');
               end if;
               if V.Kind = Object_Kind then
                  Quote (Into, V.Ref.Names (I));
                  Append (Into, ':');
               end if;
               Write (Into, V.Ref.Items (I));
            end loop;
            Append (Into, (if V.Kind = Array_Kind then ']' else '}'));
      end case;
   end Write;

   function Image (V : Value) return String is
      R : Unbounded_String;
   begin
      Write (R, V);
      return To_String (R);
   end Image;

   -----------
   -- Parse --
   -----------

   --  Recursive descent over Text without a separate list of tokens. P is the next character to look at; each function
   --  below leaves it behind what it has read.
   function Parse (Text : String) return Value is

      P : Positive := Text'First;

      procedure Fail (Why : String) with No_Return is
      begin
         raise Format_Error with Why & " at" & Natural'Image (P - Text'First);
      end Fail;

      --  NUL stands for the end. A NUL inside Text needs no care: it is not allowed anywhere in JSON.
      function Here return Character is (if P <= Text'Last then Text (P) else ASCII.NUL);

      procedure Skip is
      begin
         while P <= Text'Last and then Text (P) in ' ' | ASCII.LF | ASCII.CR | ASCII.HT loop
            P := P + 1;
         end loop;
      end Skip;

      --  Reads exactly Word, or fails
      procedure Expect (Word : String) is
      begin
         if P + Word'Length - 1 > Text'Last or else Text (P .. P + Word'Length - 1) /= Word then
            Fail ("expected " & Word);
         end if;
         P := P + Word'Length;
      end Expect;

      --  The four digits after \u
      function Hex_4 return Natural is
         R : Natural := 0;
      begin
         for K in 1 .. 4 loop
            case Here is
               when '0' .. '9' => R := R * 16 + Character'Pos (Here) - 48;
               when 'a' .. 'f' => R := R * 16 + Character'Pos (Here) - 87;
               when 'A' .. 'F' => R := R * 16 + Character'Pos (Here) - 55;
               when others     => Fail ("wrong \u");
            end case;
            P := P + 1;
         end loop;
         return R;
      end Hex_4;

      function UTF_8 (C : Natural) return String is
        (if C < 16#80# then [Character'Val (C)]
         elsif C < 16#800# then Character'Val (16#C0# + C / 64) & Character'Val (16#80# + C mod 64)
         elsif C < 16#1_0000# then
           Character'Val (16#E0# + C / 4096) & Character'Val (16#80# + C / 64 mod 64) & Character'Val (16#80# + C mod 64)
         else Character'Val (16#F0# + C / 262_144) & Character'Val (16#80# + C / 4096 mod 64)
              & Character'Val (16#80# + C / 64 mod 64) & Character'Val (16#80# + C mod 64));

      --  A string with its quotes. From .. P - 1 is the part without escapes that is not in R yet.
      --  Characters beyond U+FFFF arrive as two escapes, a high and a low surrogate, and are put together again.
      function Quoted return String is
         R    : Unbounded_String;
         From : Positive;
         C    : Natural;
      begin
         Expect ("""");
         From := P;
         loop
            if P > Text'Last or else Text (P) < ' ' then
               Fail ("string without end");
            end if;
            exit when Text (P) = '"';
            if Text (P) = '\' then
               Append (R, Text (From .. P - 1));
               P := P + 2;
               if P - 1 > Text'Last then
                  Fail ("string without end");
               end if;
               case Text (P - 1) is
                  when '"' | '\' | '/' => Append (R, Text (P - 1));
                  when 'n' => Append (R, ASCII.LF);
                  when 't' => Append (R, ASCII.HT);
                  when 'r' => Append (R, ASCII.CR);
                  when 'b' => Append (R, ASCII.BS);
                  when 'f' => Append (R, ASCII.FF);
                  when 'u' =>
                     C := Hex_4;
                     if C in 16#D800# .. 16#DBFF# and then P + 5 <= Text'Last and then Text (P .. P + 1) = "\u" then
                        declare
                           Next : constant Positive := P;
                           Low  : Natural;
                        begin
                           P := P + 2;
                           Low := Hex_4;
                           if Low in 16#DC00# .. 16#DFFF# then
                              C := 16#1_0000# + (C - 16#D800#) * 1024 + Low - 16#DC00#;
                           else
                              P := Next;                            --  not the other half: read on its own
                           end if;
                        end;
                     end if;
                     if C in 16#D800# .. 16#DFFF# then
                        C := 16#FFFD#;                              --  half a character
                     end if;
                     Append (R, UTF_8 (C));
                  when others => Fail ("wrong escape");
               end case;
               From := P;
            else
               P := P + 1;
            end if;
         end loop;
         Append (R, Text (From .. P - 1));
         P := P + 1;
         return To_String (R);
      end Quoted;

      function Any (Depth : Natural) return Value is
         From : Positive;
      begin
         if Depth > Max_Depth then
            Fail ("nested too deeply");
         end if;
         Skip;
         case Here is
            when '{' =>
               return R : constant Value := New_Object do
                  P := P + 1;
                  Skip;
                  if Here = '}' then
                     P := P + 1;
                  else
                     loop
                        Skip;
                        declare
                           Key : constant String := Quoted;
                        begin
                           Skip;
                           Expect (":");
                           R.Set (Key, Any (Depth + 1));
                        end;
                        Skip;
                        exit when Here /= ',';
                        P := P + 1;
                     end loop;
                     Expect ("}");
                  end if;
               end return;
            when '[' =>
               return R : constant Value := New_Array do
                  P := P + 1;
                  Skip;
                  if Here = ']' then
                     P := P + 1;
                  else
                     loop
                        R.Append (Any (Depth + 1));
                        Skip;
                        exit when Here /= ',';
                        P := P + 1;
                     end loop;
                     Expect ("]");
                  end if;
               end return;
            when '"' => return +Quoted;
            when 't' => Expect ("true"); return +True;
            when 'f' => Expect ("false"); return +False;
            when 'n' => Expect ("null"); return Null_Value;
            when '-' | '0' .. '9' =>
               From := P;
               while Here in '0' .. '9' | '-' | '+' | '.' | 'e' | 'E' loop
                  P := P + 1;
               end loop;
               declare
                  N : Number;
               begin
                  N := Number'Value (Text (From .. P - 1));
                  return To_Value (N);
               exception
                  when Constraint_Error => Fail ("wrong number");
               end;
            when others => Fail ("unexpected character");
         end case;
      end Any;

   begin
      return R : constant Value := Any (0) do
         Skip;
         if P <= Text'Last then
            Fail ("text after the value");
         end if;
      end return;
   end Parse;

end JSON;
