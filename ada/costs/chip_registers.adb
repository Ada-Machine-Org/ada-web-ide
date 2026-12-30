--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Characters.Handling;
with Ada.Containers.Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Decoder;
with Interfaces;
with Long_Texts;

package body Chip_Registers with SPARK_Mode => Off is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   use Ada.Characters.Handling, Ada.Strings.Unbounded, Interfaces;

   package Name_Maps is new Ada.Containers.Ordered_Maps (Word, Unbounded_String);
   Registers : Name_Maps.Map;                               --  by address
   Blocks    : Name_Maps.Map;                               --  by base

   function Image (W : Word) return String is
      S : constant String := W'Image;
   begin
      return S (S'First + 1 .. S'Last);
   end Image;

   package Text_Vectors is new Ada.Containers.Vectors (Positive, Unbounded_String);

   --  Names, numbers, "=>", ".." and single characters, without comments
   function Split (Text : String) return Text_Vectors.Vector is
      I, First : Positive := Text'First;
   begin
      return Found : Text_Vectors.Vector do
         while I <= Text'Last loop
            First := I;
            if I < Text'Last and then Text (I .. I + 1) = "--" then
               while I <= Text'Last and then Text (I) /= ASCII.LF loop
                  I := I + 1;
               end loop;
            elsif Is_Alphanumeric (Text (I)) then
               while I <= Text'Last and then (Is_Alphanumeric (Text (I)) or else Text (I) in '_' | '#') loop
                  I := I + 1;
               end loop;
               Found.Append (To_Unbounded_String (Text (First .. I - 1)));
            elsif Text (I) <= ' ' then
               I := I + 1;
            else
               I := I + (if I < Text'Last and then Text (I .. I + 1) in "=>" | ".." then 2 else 1);
               Found.Append (To_Unbounded_String (Text (First .. I - 1)));
            end if;
         end loop;
      end return;
   end Split;

   procedure Add (Text : String) is
      T : constant Text_Vectors.Vector := Split (Text);

      type Component is record
         Name  : Unbounded_String;
         Place : Word;
      end record;
      package Component_Vectors is new Ada.Containers.Vectors (Positive, Component);

      --  What is known of a type: an array has Of_Type, a record Parts, a range of numbers First and Last. Size is in
      --  bytes, 0 if it is not known.
      type Shape is record
         First, Last : Word := 0;
         Size        : Word := 0;
         Index, Of_Type : Unbounded_String;
         Parts       : Component_Vectors.Vector;
      end record;
      package Shape_Maps is new Ada.Containers.Ordered_Maps (Unbounded_String, Shape);
      Shapes : Shape_Maps.Map;                              --  by name in lower case

      Block : Unbounded_String;
      Base  : Word := 0;
      I     : Positive := 1;

      function Token (N : Positive) return String is (if N <= T.Last_Index then To_String (T (N)) else "");
      function Lower (N : Positive) return String is (To_Lower (Token (N)));
      function Key (S : String) return Unbounded_String is (To_Unbounded_String (To_Lower (S)));
      function Number (N : Positive) return Word is (Word'Value (Token (N)));
      function Known (S : Unbounded_String) return Shape
        is (if Shapes.Contains (S) then Shapes (S) else (others => <>));

      procedure Change (Name : String; Process : not null access procedure (S : in out Shape)) is
         S : Shape := Known (Key (Name));
      begin
         Process (S);
         Shapes.Include (Key (Name), S);
      end Change;

      procedure Name_It (Name : String; Address : Word; Of_Type : Unbounded_String) is
         S : constant Shape := Known (Of_Type);
         E : constant Shape := Known (S.Of_Type);
      begin
         if Length (S.Of_Type) > 0 then
            --  A block has at most 4096 bytes; without this, a type with all numbers as its index would take for ever.
            if E.Size > 0 and then Known (S.Index).Last - Known (S.Index).First < 4096 then
               for N in Known (S.Index).First .. Known (S.Index).Last loop
                  Name_It (Name & " (" & Image (N) & ")", Address + (N - Known (S.Index).First) * E.Size, S.Of_Type);
               end loop;
            end if;
         elsif not S.Parts.Is_Empty and then S.Size > 4 then
            for P of S.Parts loop
               Registers.Include (Address + P.Place, To_Unbounded_String (Name & ".") & P.Name);
            end loop;
         else
            Registers.Include (Address, To_Unbounded_String (Name));
         end if;
      end Name_It;

      --  The number of bits, which may be a product, that starts at N
      function Bits (N : Positive) return Word is (Number (N) * (if Token (N + 1) = "*" then Number (N + 2) else 1));

      --  "Name : Type with ..., Address => ...;" from I on
      procedure Read_Variable is
         N : Positive := I + 2;
      begin
         while Token (N) not in ";" | "" loop
            if Lower (N) = "address" and then Token (N + 1) = "=>" then
               if Lower (N + 2) = "base" then
                  Name_It (To_String (Block) & "." & Token (I),
                           Base + (if Token (N + 3) = "+" then Number (N + 4) else 0), Key (Token (I + 2)));
               elsif Lower (N + 4) = "to_address" then      --  System ' To_Address ( 16#25# )
                  Name_It (To_String (Block) & "." & Token (I), Number (N + 6), Key (Token (I + 2)));
               end if;
            end if;
            N := N + 1;
         end loop;
      end Read_Variable;

      --  "for Name use record ... end record", from I on
      procedure Read_Layout is
         N : Positive := I + 4;
         S : Shape := Known (Key (Token (I + 1)));
      begin
         S.Parts.Clear;
         while Lower (N) not in "end" | "" loop
            if Lower (N + 1) = "at" then
               S.Parts.Append (Component'(To_Unbounded_String (Token (N)), Number (N + 2)));
            end if;
            N := N + 1;
         end loop;
         Shapes.Include (Key (Token (I + 1)), S);
      end Read_Layout;

      procedure Read_Type (Name : String) is
         N : Positive := I + 3;

         procedure Set (S : in out Shape) is
         begin
            if Lower (I + 3) = "array" then
               S.Index := Key (Token (I + 5));
               S.Of_Type := Key (Token (I + 8));
            end if;
            while Token (N) not in ";" | "" loop
               if Lower (N) = "range" and then Token (N + 2) = ".." and then Lower (I) = "subtype" then
                  S.First := Number (N + 1);
                  S.Last := Number (N + 3);
               end if;
               N := N + 1;
            end loop;
         end Set;
      begin
         Change (Name, Set'Access);
      end Read_Type;

      procedure Set_Size (S : in out Shape) is
      begin
         S.Size := Bits (I + 5) / 8;
      end Set_Size;
   begin
      Shapes.Include (Key ("Unsigned_8"), (Size => 1, others => <>));
      Shapes.Include (Key ("Unsigned_16"), (Size => 2, others => <>));
      Shapes.Include (Key ("Unsigned_32"), (Size => 4, others => <>));
      while I <= T.Last_Index loop
         if Lower (I) = "package" and then Length (Block) = 0 then
            I := I + 1;
            while Token (I + 1) = "." loop
               I := I + 2;
            end loop;
            Block := T (I);
         elsif Lower (I) = "base" and then Token (I + 1) = ":" and then Lower (I + 2) = "constant" then
            while Token (I) not in ";" | "" loop
               if Lower (I) = "to_address" then
                  Base := Number (I + 2);
                  Blocks.Include (Base, Block);
               end if;
               I := I + 1;
            end loop;
         elsif Lower (I) in "type" | "subtype" and then Lower (I + 2) = "is" then
            Read_Type (Token (I + 1));
         elsif Lower (I) = "for" and then Lower (I + 3) = "record" then
            Read_Layout;
         elsif Lower (I) = "for" and then Lower (I + 3) = "size" then          --  for Name ' Size use 64
            Change (Token (I + 1), Set_Size'Access);
         elsif Token (I + 1) = ":" and then Is_Letter (Element (T (I), 1)) and then Lower (I + 2) /= "constant" then
            Read_Variable;
         end if;
         I := I + 1;
      end loop;
   exception
      when Constraint_Error => null;                        --  not one of these packages: keep what was found
   end Add;

   procedure Clear is
   begin
      Registers.Clear;
      Blocks.Clear;
   end Clear;

   function Name_At (Address : Word) return String
     is (if Registers.Contains (Address) then To_String (Registers (Address)) else "");

   function Block_At (Address : Word) return String is
      C : constant Name_Maps.Cursor := Blocks.Floor (Address);
   begin
      if not Name_Maps.Has_Element (C) or else Address - Name_Maps.Key (C) >= 4096 then
         return "";
      end if;
      return To_String (Blocks (C)) & (if Address = Name_Maps.Key (C) then ""
                                       else "+" & Decoder.Hex (Address - Name_Maps.Key (C)));
   end Block_At;

end Chip_Registers;
