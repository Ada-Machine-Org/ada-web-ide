--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Growing;

package body Names is

   type String_Access is access String;

   type Spelling is record
      Text   : String_Access;
      Next   : Name;  --  in the same bucket

      --  0 if not asked for yet, 1 if there is none. Worked out when it is first asked for, since that may add a
      --  spelling. Number 1 can say "none" because its own text is in no bucket: Name_Of never returns it.
      Parent : Name;
   end record;
   package Spelling_Lists is new Growing (Spelling);

   Known : Spelling_Lists.List;                             --  the index is the number
   type Hash is mod 2**14;
   Buckets : array (Hash) of Name := [others => Nameless];

   function Name_Of (S : String) return Name is
      H : Hash := 0;
      N : Name;
   begin
      if S = "" then
         return Nameless;
      end if;
      for C of S loop
         H := H * 31 + Character'Pos (C);
      end loop;
      N := Buckets (H);
      while N /= Nameless loop
         if Known.Data (Natural (N)).Text.all = S then
            return N;
         end if;
         N := Known.Data (Natural (N)).Next;
      end loop;
      declare
         Text : constant String_Access := new String (1 .. S'Length);  --  so that all start at 1
      begin
         Text.all := S;
         Spelling_Lists.Append (Known, (Text, Buckets (H), 0));
      end;
      N := Name (Known.Count - 1);
      Buckets (H) := N;
      return N;
   end Name_Of;

   function Image (N : Name) return String is (if N = Nameless then "" else Known.Data (Natural (N)).Text.all);

   function Is_Below (N, Parent : Name) return Boolean is
   begin
      if N = Nameless or else Parent = Nameless then
         return False;
      end if;
      declare
         A : String renames Known.Data (Natural (N)).Text.all;
         B : String renames Known.Data (Natural (Parent)).Text.all;
      begin
         return A'Length > B'Length and then A (B'Last + 1) = '.' and then A (B'Range) = B;
      end;
   end Is_Below;

   function Parent (N : Name) return Name is
      P : Name;
   begin
      if N = Nameless then
         return Nameless;
      end if;
      P := Known.Data (Natural (N)).Parent;
      if P = 0 then
         P := 1;
         declare
            T : constant String := Image (N);
         begin
            for I in reverse T'Range loop
               if T (I) = '.' then
                  P := Name'Max (1, Name_Of (T (1 .. I - 1)));
                  exit;
               end if;
            end loop;
         end;
         Known.Data (Natural (N)).Parent := P;
      end if;
      return (if P = 1 then Nameless else P);
   end Parent;

   function Child (N, Simple : Name) return Name is (Name_Of (Image (N) & "." & Image (Simple)));

   function First_Part (N : Name) return Name is
      R : Name := N;
   begin
      while Parent (R) /= Nameless loop
         R := Parent (R);
      end loop;
      return R;
   end First_Part;

begin
   Spelling_Lists.Append (Known, (new String'(""), 0, 1));  --  Nameless
   Spelling_Lists.Append (Known, (new String'("."), 0, 1));  --  its number stands for "no parent"
end Names;
