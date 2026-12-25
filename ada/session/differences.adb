--  SPDX-License-Identifier: AGPL-3.0-or-later
package body Differences is

   function Between (Old, Now : Number_Vectors.Vector) return Hunk_Vectors.Vector is
      A : constant Natural := Natural (Old.Length);
      B : constant Natural := Natural (Now.Length);
      Head, Tail : Natural := 0;                --  equal at both ends
      N, M : Natural;
      Result : Hunk_Vectors.Vector;

      function Same (X, Y : Positive) return Boolean is (Old (Head + X) = Now (Head + Y));

      procedure Compare is
         --  Furthest place reached on each diagonal K = X - Y, for each distance: Reached holds the rows of all
         --  distances, row D from Row (D) on with the diagonals -D, -D + 2 .. D.
         Reached : Number_Vectors.Vector;
         function Row (D : Natural) return Natural is (D * (D + 1) / 2);
         function Place (D : Natural; K : Integer) return Natural is (Reached (Row (D) + (K + D) / 2 + 1));
         function Down (D : Natural; K : Integer) return Boolean is
           (K = -D or else (K /= D and then Place (D - 1, K - 1) < Place (D - 1, K + 1)));
         function Start (D : Natural; K : Integer) return Natural is
           (if D = 0 then 0 elsif Down (D, K) then Place (D - 1, K + 1) else Place (D - 1, K - 1) + 1);

         procedure Back (Last : Natural) is
            X : Natural := N;
            Y : Natural := M;
            Back_To : Hunk_Vectors.Vector;      --  single steps, the last one first
         begin
            for D in reverse 1 .. Last loop
               declare
                  K : constant Integer := X - Y;
                  Went_Down : constant Boolean := Down (D, K);
                  From : constant Natural := Start (D, K);
               begin
                  X := From;
                  Y := From - K;
                  if Went_Down then
                     Back_To.Append (Hunk'(Head + X + 1, 0, Head + Y, 1));
                     Y := Y - 1;
                  else
                     Back_To.Append (Hunk'(Head + X, 1, Head + Y + 1, 0));
                     X := X - 1;
                  end if;
               end;
            end loop;
            for H of reverse Back_To loop       --  neighbours become one hunk
               if not Result.Is_Empty
                 and then Result.Last_Element.Old_First + Result.Last_Element.Old_Count = H.Old_First
                 and then Result.Last_Element.New_First + Result.Last_Element.New_Count = H.New_First
               then
                  Result (Result.Last_Index).Old_Count := Result.Last_Element.Old_Count + H.Old_Count;
                  Result (Result.Last_Index).New_Count := Result.Last_Element.New_Count + H.New_Count;
               else
                  Result.Append (H);
               end if;
            end loop;
         end Back;
      begin
         for D in 0 .. Integer'Min (N + M, Max_Distance) loop
            for Step in 0 .. D loop
               declare
                  K : constant Integer := 2 * Step - D;
                  X : Natural := Start (D, K);
               begin
                  --  Diagonals may leave the sequences; those places never match and never end the search.
                  while X < N and then X - K in 0 .. M - 1 and then Same (X + 1, X - K + 1) loop
                     X := X + 1;
                  end loop;
                  Reached.Append (X);
                  if X >= N and then X - K >= M and then K = N - M then
                     Back (D);
                     return;
                  end if;
               end;
            end loop;
         end loop;
         Result.Append (Hunk'(Head + 1, N, Head + 1, M));
      end Compare;
   begin
      while Head < A and then Head < B and then Old (Head + 1) = Now (Head + 1) loop
         Head := Head + 1;
      end loop;
      while Tail < A - Head and then Tail < B - Head and then Old (A - Tail) = Now (B - Tail) loop
         Tail := Tail + 1;
      end loop;
      N := A - Head - Tail;
      M := B - Head - Tail;
      if N = 0 and then M = 0 then
         null;
      elsif N = 0 or else M = 0 then
         Result.Append (Hunk'(Head + 1, N, Head + 1, M));
      else
         Compare;
      end if;
      return Result;
   end Between;

end Differences;
