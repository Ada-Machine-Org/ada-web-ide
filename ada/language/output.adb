--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Unbounded;
with Bridge;
with Syntax; use Syntax;
with Tokens; use Tokens;

package body Output is

   procedure Put (N : Integer) is
   begin
      Integer_Lists.Append (Numbers, N);
   end Put;

   function Bits (A, B, C : Boolean := False) return Integer is (Boolean'Pos (A) + 2 * Boolean'Pos (B) + 4 * Boolean'Pos (C));

   procedure Put (S : Source) is
   begin
      Integer_Lists.Reserve (Numbers, Numbers.Count + 4 * S.Comments.Count + 6 * S.List.Count + 4);
      Put (S.Comments.Count);
      for I in 0 .. S.Comments.Count - 1 loop
         declare
            C : Comment renames S.Comments.Data (I);
         begin
            Put (C.At_Unit);
            Put (C.At_Unit + C.Length);
            Put (C.Column);
            Put (Bits (C.Verbatim, C.Blank, C.Own));
         end;
      end loop;
      --  Comments come in the order of the text, so a token only says how many of them are its own.
      Put (S.List.Count);
      for I in 0 .. S.List.Count - 1 loop
         declare
            T : Token renames S.List.Data (I);
         begin
            Put (T.At_Unit);
            Put (T.At_Unit + T.Length);
            Put (T.Column);
            Put (4 * Kinds'Pos (T.Kind) + Bits (T.Blank, T.Gap_Blank));
            Put (T.Lead.Last - T.Lead.First);
            Put (T.Trail.Last - T.Trail.First);
         end;
      end loop;
   end Put;

   procedure Put (R : Token_Range) is
   begin
      Put (R.First);
      Put (R.Last);
   end Put;

   procedure Put_Items (T : Tree; First : Natural) is
      Count_At : constant Natural := Numbers.Count;
      I        : Natural := First;
      N        : Natural := 0;
   begin
      Put (0);
      while I /= 0 loop
         N := N + 1;
         declare
            X        : Item renames T.Items.Data (I);
            P        : Natural := X.Parts;
            Parts_At : Natural;
            Parts    : Natural := 0;
         begin
            Put (Item_Kinds'Pos (X.Kind));
            Put (Bits (X.Is_Generic, X.Is_Complete, X.Is_Renaming) + 8 * Bits (X.Is_Type, X.Start >= 0, X.Label >= 0) +
                   64 * Bits (X.Name.First >= 0, X.Is_At >= 0, X.Head.First >= 0) + 512 * Boolean'Pos (X.Is_Concurrent));
            Put (X.A);
            Put (X.B);
            if X.Is_Generic then
               Put (X.Generic_At);
            end if;
            if X.Start >= 0 then
               Put (X.Start);
            end if;
            if X.Name.First >= 0 then
               Put (X.Name);
            end if;
            Put (X.What);
            if X.Is_At >= 0 then
               Put (X.Is_At);
               Put (X.Begin_At);
               Put (X.End_At);
            end if;
            if X.Head.First >= 0 then
               Put (X.Head);
            end if;
            Parts_At := Numbers.Count;
            Put (0);
            while P /= 0 loop
               Parts := Parts + 1;
               declare
                  Y : Part renames T.Parts.Data (P);
               begin
                  Put (Bits (Y.Is_List, Y.Is_Arm, Y.Closes) + 8 * Roles'Pos (Y.Role));
                  Put (Y.Indent);
                  if Y.Is_List then
                     Put_Items (T, Y.First);
                  else
                     Put (Y.Line);
                     if Y.Closes then
                        Put (Y.End_Name);
                     end if;
                  end if;
                  P := Y.Next;
               end;
            end loop;
            Numbers.Data (Parts_At) := Parts;
            I := X.Next;
         end;
      end loop;
      Numbers.Data (Count_At) := N;
   end Put_Items;

   procedure Put (T : Tree) is
   begin
      Put (T.Source);
      Put_Items (T, T.First);
   end Put;

   procedure Send is
      Data : Bridge.Bytes (1 .. 4 * Numbers.Count) with Import, Address => Numbers.Data (0)'Address;
   begin
      Bridge.Answer (Data);
      Integer_Lists.Clear (Numbers);
   end Send;

   function Problems (S : Source) return JSON.Value is
      List : constant JSON.Value := JSON.New_Array;
   begin
      for I in 0 .. S.Problems.Count - 1 loop
         declare
            P   : Problem renames S.Problems.Data (I);
            One : constant JSON.Value := JSON.New_Array;
         begin
            One.Append (JSON."+" (P.From));
            One.Append (JSON."+" (P.To));
            One.Append (JSON."+" (Ada.Strings.Unbounded.To_String (P.Message)));
            if P.By_Parser then
               One.Append (JSON."+" (P.After));
            end if;
            List.Append (One);
         end;
      end loop;
      return List;
   end Problems;

end Output;
