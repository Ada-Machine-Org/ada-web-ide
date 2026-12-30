--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Unbounded;
with Bridge;
with Syntax;
use Syntax;
with Tokens;
use Tokens;

package body Output is

   procedure Put (N : Integer) is
   begin
      Integer_Lists.Append (Numbers, N);
   end Put;

   --  Three flags as the lowest bits, A first
   function Bits (A, B, C : Boolean := False) return Integer is
     (Boolean'Pos (A) + 2 * Boolean'Pos (B) + 4 * Boolean'Pos (C));

   procedure Put (S : Source) is
   begin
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

      --  Comments come in the order of the text, so a token only says how many of them
      --  are its own.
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

   --  The page counts items in the order in which they are sent, which is not that of Tree.Items. Order has the number
   --  the page gives to each item of the last tree; it stays for the declarations that follow.
   Sent  : Natural := 0;
   Order : Integer_Lists.List;

   --  A list of items from First on, with all that is inside. Lengths are only known at the end of a list, so they are
   --  written over a 0 that was put in their place.
   procedure Put_Items (T : Tree; First : Natural) is
      Count_At : constant Natural := Numbers.Count;
      I        : Natural := First;
      N        : Natural := 0;
   begin
      Put (0);
      while I /= 0 loop
         N := N + 1;
         Order.Data (I) := Sent;
         Sent := Sent + 1;
         declare
            X        : Item renames T.Items.Data (I);
            P        : Natural := X.Parts;
            Parts_At : Natural;
            Parts    : Natural := 0;
         begin
            Put (Item_Kinds'Pos (X.Kind));
            Put
              (Bits (X.Is_Generic, X.Is_Complete, X.Is_Renaming)
                 + 8 * Bits (X.Is_Type, X.Start >= 0, X.Label >= 0)
                 + 64 * Bits (X.Name.First >= 0, X.Is_At >= 0, X.Head.First >= 0)
                 + 512 * Boolean'Pos (X.Is_Concurrent));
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
      Integer_Lists.Clear (Order);
      for I in 0 .. T.Items.Count - 1 loop
         Integer_Lists.Append (Order, 0);
      end loop;
      Sent := 0;
      Put_Items (T, T.First);
   end Put;

   procedure Put (U : Model.Declarations_Of_Unit) is
      use Model;

      function Item_Number (I : Integer) return Integer is (if I < 0 then I else Order.Data (I));

      procedure Put (L : Place_Lists.List; Is_Item : Boolean := False) is
      begin
         Put (L.Count);
         for I in 0 .. L.Count - 1 loop
            Put (if Is_Item then Item_Number (L.Data (I).Of_What) else L.Data (I).Of_What);
            Put (L.Data (I).Tokens);
         end loop;
      end Put;

      procedure Put_Set (R : Token_Range) is
      begin
         if Is_Set (R) then
            Put (R);
         end if;
      end Put_Set;

      procedure Put (S : Symbol) is
      begin
         Put (Symbol_Kinds'Pos (S.Kind));
         Put
           (Bits (S.Is_Private, S.Is_Generic, S.Is_Instance)
              + 8 * Bits (S.Is_Function, S.Is_Entry, S.Is_Complete)
              + 64 * Bits (S.Is_Abstract, S.Is_Subtype, S.Is_Constant)
              + 512 * Bits (S.Is_Loop, S.Is_Handler, S.Is_Callback)
              + 4096 * Bits (S.Is_Formal, S.Has_Mode, S.Has_Profile)
              + 2**15 * Bits (Is_Set (S.Subtype_Mark), Is_Set (S.Init), Is_Set (S.Definition))
              + 2**18 * Bits (S.Has_Members, S.Has_Full, S.Profile_End >= 0)
              + 2**21 * Sides'Pos (S.Side));
         Put (S.Tok);
         Put (S.Scope);
         Put (Item_Number (S.Item));
         Put (S.Target);
         Put (S.Owner);
         Put (S.Index);
         Put (S.Of_Type);
         Put (S.Inside);
         Put (S.Formals);
         if S.Has_Mode then
            Put (S.Mode);
         end if;
         if S.Has_Profile then
            Put (S.First_Parameter);
            Put (S.Parameters);
         end if;
         Put_Set (S.Subtype_Mark);
         Put_Set (S.Init);
         Put_Set (S.Definition);
         if S.Profile_End >= 0 then
            Put (S.Profile_End);
         end if;
      end Put;

      From : Natural := 0;
   begin
      Put (U.Scopes.Count);
      for I in 0 .. U.Scopes.Count - 1 loop
         declare
            S : Scope renames U.Scopes.Data (I);
         begin
            Put (S.Owner);
            Put (S.Parent);
            Put (S.A);
            Put (S.B);
            Put (Item_Number (S.Item));
            Put (Boolean'Pos (S.Is_Around));
         end;
      end loop;
      Put (U.Symbols.Count);
      for I in 0 .. U.Symbols.Count - 1 loop
         Put (U.Symbols.Data (I));
      end loop;
      Put (U.Uses);
      Put (U.Withs, Is_Item => True);
      Put (U.Ends);
      Put (U.Main);
      Put (Item_Number (U.Main_Item));
      Put (U.Root);
      while From < U.Scope_At.Count loop  --  runs of tokens in the same scope
         declare
            To : Natural := From + 1;
         begin
            while To < U.Scope_At.Count and then U.Scope_At.Data (To) = U.Scope_At.Data (From) loop
               To := To + 1;
            end loop;
            Put (U.Scope_At.Data (From));
            Put (To);
            From := To;
         end;
      end loop;
   end Put;

   procedure Send is
   begin
      if Numbers.Count = 0 then
         Bridge.Answer (Bridge.No_Bytes);
         return;
      end if;
      declare
         Data : Bridge.Bytes (1 .. 4 * Numbers.Count) with Import, Address => Numbers.Data (0)'Address;
      begin
         Bridge.Answer (Data);
      end;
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
