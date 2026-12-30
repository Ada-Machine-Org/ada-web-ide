--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Unchecked_Deallocation;
with Storage.Declarations; use Storage.Declarations;
with Storage.Strings; use Storage.Strings;

package body Storage.Merges is

   package Numbers is new Ada.Containers.Indefinite_Ordered_Maps (String, Positive);

   --  Places or numbers of lines. All such arrays here begin at 1.
   type Integers is array (Positive range <>) of Natural;

   Largest_Table : constant := 6_000_000;                   --  entries; beyond it the differing middle counts as one change

   --  For each of A the place of the same one in B, or 0; the places rise, and as many as possible are found.
   --  This is the longest common subsequence by the usual table. What is equal at the beginning and end is matched
   --  beforehand, which costs no pairs and keeps the table small: most changes touch few lines. If it still
   --  were larger than Largest_Table, nothing in between is matched; the result is correct then, only coarser.
   function Match (A, B : Integers) return Integers is
      First       : Positive := 1;
      Last_A      : Natural := A'Length;
      Last_B      : Natural := B'Length;
      type Table is array (Natural range <>, Natural range <>) of Natural;
      type Table_Access is access Table;
      procedure Free is new Ada.Unchecked_Deallocation (Table, Table_Access);

      --  L (X, Y): how many pairs can be found at most in A (X ..) and B (Y ..); on the heap, because it may be large
      L           : Table_Access;
      I, J        : Positive;
   begin
      return R : Integers (A'Range) := [others => 0] do
         while First <= Last_A and then First <= Last_B and then A (First) = B (First) loop
            R (First) := First;
            First := First + 1;
         end loop;
         while Last_A >= First and then Last_B >= First and then A (Last_A) = B (Last_B) loop
            R (Last_A) := Last_B;
            Last_A := Last_A - 1;
            Last_B := Last_B - 1;
         end loop;
         if Last_A < First or else Last_B < First
           or else Long_Float (Last_A - First + 2) * Long_Float (Last_B - First + 2) > Long_Float (Largest_Table)
         then
            return;
         end if;
         L := new Table'(First .. Last_A + 1 => [First .. Last_B + 1 => 0]);
         for X in reverse First .. Last_A loop
            for Y in reverse First .. Last_B loop
               L (X, Y) := (if A (X) = B (Y) then L (X + 1, Y + 1) + 1 else Natural'Max (L (X + 1, Y), L (X, Y + 1)));
            end loop;
         end loop;
         I := First;
         J := First;
         while I <= Last_A and then J <= Last_B loop
            if A (I) = B (J) then
               R (I) := J;
               I := I + 1;
               J := J + 1;
            elsif L (I + 1, J) >= L (I, J + 1) then
               I := I + 1;
            else
               J := J + 1;
            end if;
         end loop;
         Free (L);
      end return;
   end Match;

   --  Adds agreed text, to the last piece if that is no conflict: so two such pieces never follow each other.
   procedure Add (R : in out Piece_Vectors.Vector; Text : String) is
   begin
      if Text = "" then
         return;
      elsif R.Is_Empty or else R.Last_Element.Conflict then
         R.Append (Piece'(Text => To_Unbounded_String (Text), others => <>));
      else
         Append (R (R.Last_Index).Text, Text);
      end if;
   end Add;

   procedure Add_Conflict (R : in out Piece_Vectors.Vector; Ours, Theirs, Name : String) is
   begin
      R.Append (Piece'(True, Null_Unbounded_String, To_Unbounded_String (Ours), To_Unbounded_String (Theirs), To_Unbounded_String (Name)));
   end Add_Conflict;

   --  Both sides are matched with the base. A base line that has a partner on both sides is an anchor; between two
   --  anchors lies a region with text of the base, of ours and of theirs, any of them perhaps empty. Within a
   --  region the usual rule holds: if one side is as the base, the other one counts; if both are alike, either;
   --  else it is a conflict. Because the partners rise, B, O and T never go back.
   function By_Lines (Base, Ours, Theirs : String; Name : String := "") return Piece_Vectors.Vector is
      Known : Numbers.Map;

      --  Where each line starts, with one more entry for the end
      function Starts_Of (S : String) return Integers is
         N : Natural := 0;
      begin
         for I in S'Range loop
            if S (I) = LF or else I = S'Last then
               N := N + 1;
            end if;
         end loop;
         return R : Integers (1 .. N + 1) do
            N := 1;
            R (1) := S'First;
            for I in S'Range loop
               if S (I) = LF or else I = S'Last then
                  N := N + 1;
                  R (N) := I + 1;
               end if;
            end loop;
         end return;
      end Starts_Of;

      --  Equal lines of the three texts get the same number, so that Match compares numbers instead of strings.
      function Numbered (S : String; At_Line : Integers) return Integers is
      begin
         return R : Integers (1 .. At_Line'Last - 1) do
            for I in R'Range loop
               declare
                  Line : String renames S (At_Line (I) .. At_Line (I + 1) - 1);
               begin
                  if not Known.Contains (Line) then
                     Known.Insert (Line, Natural (Known.Length) + 1);
                  end if;
                  R (I) := Known (Line);
               end;
            end loop;
         end return;
      end Numbered;

      LB : constant Integers := Starts_Of (Base);
      LO : constant Integers := Starts_Of (Ours);
      LT : constant Integers := Starts_Of (Theirs);
      NB : constant Integers := Numbered (Base, LB);
      MO : constant Integers := Match (NB, Numbered (Ours, LO));
      MT : constant Integers := Match (NB, Numbered (Theirs, LT));
      B, O, T : Positive := 1;
      R       : Piece_Vectors.Vector;
   begin
      loop
         --  Lines that all three have
         while B <= NB'Last and then MO (B) = O and then MT (B) = T loop
            Add (R, Base (LB (B) .. LB (B + 1) - 1));
            B := B + 1;
            O := O + 1;
            T := T + 1;
         end loop;
         exit when B > NB'Last and then O = LO'Last and then T = LT'Last;
         declare
            Next : Positive := B;
         begin
            --  The next anchor, or the end of all three texts
            while Next <= NB'Last and then (MO (Next) = 0 or else MT (Next) = 0) loop
               Next := Next + 1;
            end loop;
            declare
               Next_O : constant Positive := (if Next <= NB'Last then MO (Next) else LO'Last);
               Next_T : constant Positive := (if Next <= NB'Last then MT (Next) else LT'Last);
               Was    : String renames Base (LB (B) .. LB (Next) - 1);
               Mine   : String renames Ours (LO (O) .. LO (Next_O) - 1);
               Other  : String renames Theirs (LT (T) .. LT (Next_T) - 1);
            begin
               if Mine = Other or else Other = Was then
                  Add (R, Mine);
               elsif Mine = Was then
                  Add (R, Other);
               else
                  Add_Conflict (R, Mine, Other, Name);
               end if;
               B := Next;
               O := Next_O;
               T := Next_T;
            end;
         end;
      end loop;
      return R;
   end By_Lines;

   --  Each version is cut into parts with unique keys. First comes one order for the keys of ours and theirs, then
   --  every key is decided on its own from its three texts, by the same rule as a region of By_Lines; "" stands
   --  for a version without this part. If that would be a conflict and all three have the part, its lines are merged.
   --  A key that only the base has is gone on both sides and needs no place in the order.
   function By_Declarations (Base, Ours, Theirs : String) return Piece_Vectors.Vector is

      type Version is record
         Parts : Part_Vectors.Vector;
         Index : Numbers.Map;
         Known : Boolean := False;
      end record;

      function Read (S : String) return Version is
      begin
         return R : Version do
            Cut (S, R.Parts, R.Known);
            if R.Known then
               for I in 1 .. R.Parts.Last_Index loop
                  R.Index.Insert (To_String (R.Parts (I).Key), I);
               end loop;
            end if;
         end return;
      end Read;

      B : constant Version := Read (Base);
      O : constant Version := Read (Ours);
      T : constant Version := Read (Theirs);

      function Has (V : Version; Key : String) return Boolean is (V.Index.Contains (Key));
      function Text (V : Version; S, Key : String) return String is
        (if Has (V, Key) then S (V.Parts (V.Index (Key)).First .. V.Parts (V.Index (Key)).Last) else "");
      function Name (V : Version; Key : String) return String is (To_String (V.Parts (V.Index (Key)).Name));

      --  If a name occurs more than once, all versions that have it need the same number: else it is not clear which is
      --  which.
      function Ambiguous return Boolean is
         function Differs (X, Y : Version) return Boolean is
         begin
            for P of X.Parts loop
               declare
                  Key : constant String := To_String (P.Key);
               begin
                  if Has (X, Key & " 2") and then Has (Y, Key) and then not Has (Y, Key & " 2") then
                     return True;
                  end if;

                  --  "type t 3" where the other has only "type t 2"
                  for I in reverse Key'Range loop
                     exit when Key (I) not in '0' .. '9' | ' ';
                     if Key (I) = ' ' and then I < Key'Last then
                        if Has (Y, Key (Key'First .. I - 1)) and then not Has (Y, Key) then
                           return True;
                        end if;
                        exit;
                     end if;
                  end loop;
               end;
            end loop;
            return False;
         end Differs;
      begin
         return Differs (B, O) or else Differs (O, B) or else Differs (B, T) or else Differs (T, B)
           or else Differs (O, T) or else Differs (T, O);
      end Ambiguous;

      --  Are the parts that V and the base share in the order of the base?
      function In_Order (V : Version) return Boolean is
         Last : Natural := 0;
      begin
         for P of V.Parts loop
            if Has (B, To_String (P.Key)) then
               if B.Index (To_String (P.Key)) < Last then
                  return False;
               end if;
               Last := B.Index (To_String (P.Key));
            end if;
         end loop;
         return True;
      end In_Order;

      R     : Piece_Vectors.Vector;
      Order : String_Vectors.Vector;

      --  Fills Order: all of Lead as it stands there, and what only Other has behind its predecessor in Other.
      procedure Arrange (Lead, Other : Version) is
         At_Key : Natural := 0;                             --  the last one of Other that has its place already
      begin
         for P of Lead.Parts loop
            Order.Append (To_String (P.Key));
         end loop;
         for P of Other.Parts loop
            declare
               Key : constant String := To_String (P.Key);
            begin
               if Has (Lead, Key) then
                  At_Key := Order.Find_Index (Key);
               else
                  --  What Lead added at the same place comes first.
                  while not Has (B, Key) and then At_Key < Order.Last_Index and then not Has (B, Order (At_Key + 1))
                    and then not Has (Other, Order (At_Key + 1))
                  loop
                     At_Key := At_Key + 1;
                  end loop;
                  Order.Insert (At_Key + 1, Key);
                  At_Key := At_Key + 1;
               end if;
            end;
         end loop;
      end Arrange;

   begin
      if not (B.Known and then O.Known and then T.Known) or else Ambiguous
      then
         return By_Lines (Base, Ours, Theirs);
      end if;

      --  If both sides moved declarations, ours lead. Lines would keep the old and the new place of a moved declaration
      --  then.
      if In_Order (T) or else not In_Order (O) then
         Arrange (Lead => O, Other => T);
      else
         Arrange (Lead => T, Other => O);
      end if;
      for Key of Order loop
         declare
            Was   : constant String := Text (B, Base, Key);
            Mine  : constant String := Text (O, Ours, Key);
            Other : constant String := Text (T, Theirs, Key);
         begin
            if Mine = Other or else Other = Was then
               Add (R, Mine);
            elsif Mine = Was then
               Add (R, Other);

            --  A declaration that moved may have left its blank lines behind.
            elsif Trimmed (Mine) = Trimmed (Other) or else Trimmed (Other) = Trimmed (Was) then
               Add (R, Mine);
            elsif Trimmed (Mine) = Trimmed (Was) then
               Add (R, Other);
            elsif Was = "" or else Mine = "" or else Other = "" then
               Add_Conflict (R, Mine, Other, (if Has (O, Key) then Name (O, Key) else Name (T, Key)));
            else
               for P of By_Lines (Was, Mine, Other, Name (O, Key)) loop
                  if P.Conflict then
                     R.Append (P);
                  else
                     Add (R, To_String (P.Text));
                  end if;
               end loop;
            end if;
         end;
      end loop;
      return R;
   end By_Declarations;

end Storage.Merges;
