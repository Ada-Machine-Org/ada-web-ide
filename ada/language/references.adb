--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Fragments;
use Fragments;
with Model;
use Model;
with Names;
with Tokens;
use Tokens;
with Units;
use Units;

package body References is

   use type Names.Name;

   procedure Read_Symbols (A : Analysis; Doc : Natural; K : Integer; G : in out Group) is
      R : Ref;
   begin
      for T in 0 .. A.Worlds.Count - 1 loop
         R := Meaning (A.Worlds.Data (T).all, Doc, K);
         if R /= Nothing then
            R := Canonical (A.Worlds.Data (T).W.all, R);
            if not Has (G, R) then
               Ref_Lists.Append (G, R);
            end if;
         end if;
      end loop;
   end Read_Symbols;

   procedure Read_Symbols_At (A : Analysis; Doc : Natural; Position_Unit : Natural; G : in out Group) is
   begin
      Read_Symbols (A, Doc, Token_At (A.Docs.Data (Doc).U.Tree.Source, Position_Unit), G);
   end Read_Symbols_At;

   procedure Find_All (A : Analysis; G : in out Group; List : in out Occurrence_Lists.List) is

      --  For each token what it means there, or Nothing if that is not in G
      type Hits is limited record
         Refs : Ref_Lists.List;
      end record;
      All_Hits : array (0 .. A.Docs.Count - 1) of Hits;
      Order    : Number_Lists.List;  --  documents as they were found
      Size     : Integer := -1;
      R        : Ref;
   begin
      while Size /= G.Count loop
         Size := G.Count;
         Number_Lists.Clear (Order);
         for T in 0 .. A.Worlds.Count - 1 loop
            for D in 0 .. A.Docs.Count - 1 loop
               if Sees (A.Worlds.Data (T).all, D) then
                  for K in 0 .. A.Worlds.Data (T).Meant.Data (D).Refs.Count - 1 loop
                     R := A.Worlds.Data (T).Meant.Data (D).Refs.Data (K);
                     if R /= Nothing and then Has (G, Canonical (A.Worlds.Data (T).W.all, R)) then
                        if (for all I in 0 .. Order.Count - 1 => Order.Data (I) /= D) then
                           Number_Lists.Append (Order, D);
                        end if;
                        while All_Hits (D).Refs.Count < Units.Size (A.Docs.Data (D).U) loop
                           Ref_Lists.Append (All_Hits (D).Refs, Nothing);
                        end loop;
                        All_Hits (D).Refs.Data (K) := R;
                        Read_Symbols (A, D, K, G);
                     end if;
                  end loop;
               end if;
            end loop;
         end loop;
      end loop;
      Occurrence_Lists.Clear (List);
      for I in 0 .. Order.Count - 1 loop
         declare
            D : constant Natural := Order.Data (I);
            U : constant Unit_Access := A.Docs.Data (D).U;
         begin
            for K in 0 .. All_Hits (D).Refs.Count - 1 loop
               if All_Hits (D).Refs.Data (K) /= Nothing then
                  Occurrence_Lists.Append
                    (List,
                     (Doc            => D,
                      Tok            => K,
                      Is_Declaration => All_Hits (D).Refs.Data (K) = (U, U.Flag.Data (K).Declared),
                      Is_Write       => Is_Write (A, D, K)));
               end if;
            end loop;
         end;
      end loop;
      for H of All_Hits loop
         Ref_Lists.Free (H.Refs);
      end loop;
      Number_Lists.Free (Order);
   end Find_All;

   function Is_Write (A : Analysis; Doc, K : Natural) return Boolean is
      U : constant Unit_Access := A.Docs.Data (Doc).U;
      S : constant Natural := Name_Start (U, K);
      E : Natural := K;
      P : Ref;
   begin
      --  To the end of the name, with indexes and components
      loop
         if V (U, E + 1) = Dot then
            E := E + 2;
         elsif V (U, E + 1) = Open_Paren then
            E := Close (U, E + 1);
         else
            exit;
         end if;
      end loop;
      if V (U, E + 1) = Assign and then (S = 0 or else V (U, S - 1) in Before_Statement) then
         return True;
      end if;
      P := Actual_Of (A, Doc, S, E).Parameter;
      return P /= Nothing and then Mode_Of (P) /= "in";
   end Is_Write;

   function Actual_Of (A : Analysis; Doc, First, Last : Natural) return Actual is
      U        : constant Unit_Access := A.Docs.Data (Doc).U;
      Is_Named : constant Boolean := V (U, First - 1) = Arrow;
      S        : constant Integer := (if Is_Named then First - 2 else First);
      Open     : Integer;
      List     : Argument_Lists.List;
      Index    : Integer := -1;
      C, P     : Ref;
   begin
      if V (U, S - 1) not in Open_Paren | Comma or else V (U, Last + 1) not in Close_Paren | Comma then
         return (others => <>);
      end if;
      Open := (if V (U, S - 1) = Open_Paren then S - 1 else Open_Around (U, S - 2));
      if Open <= 0 or else Kind (U, Open - 1) /= Identifier then
         return (others => <>);
      end if;
      Read_Arguments (U, Open, List);
      for I in 0 .. List.Count - 1 loop
         if List.Data (I).A = S then
            Index := I;
         end if;
      end loop;
      Argument_Lists.Free (List);
      for T in 0 .. A.Worlds.Count - 1 loop
         C := Meaning (A.Worlds.Data (T).all, Doc, Open - 1);
         if C /= Nothing then
            P := (if Is_Named or else Index < 0 then Nothing else Parameter_Of (C, Index));
            for I in 0 .. Sym (C).Parameters - 1 loop
               if Is_Named and then Sym (Parameter_Of (C, I)).Lower = Value (U, S) then
                  P := Parameter_Of (C, I);
                  exit;
               end if;
            end loop;
            if P /= Nothing then
               return (P, A.Worlds.Data (T));
            end if;
         end if;
      end loop;
      return (others => <>);
   end Actual_Of;

end References;
