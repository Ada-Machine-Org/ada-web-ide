--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Unicode_Text;
use Unicode_Text;

package body Paragraphs with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors

   Bullet : constant String := Character'Val (16#E2#) & Character'Val (16#80#) & Character'Val (16#A2#);  --  •

   function Is_List_Mark (W : String) return Boolean
   with Pre => W /= "" and then W'Last <= Max_Length
   is
      A : constant Integer := W'First + Boolean'Pos (W (W'First) = '(');
   begin
      return
        W = "-"
          or else W = "*"
          or else W = "+"
          or else W = Bullet
          or else (W'Last - A in 1 .. 2
                     and then W (W'Last) in '.' | ')'
                     and then (for all I in A .. W'Last - 1 => W (I) in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_'));
   end Is_List_Mark;

   --  The words of a comment, behind those that Words has
   procedure Read_Words (Text : String; C : Comment; Words : in out Word_Lists.List)
   with
     Always_Terminates,
     Pre  =>
       Text'First = 1
         and then Text'Last <= Max_Length
         and then C.To <= Text'Last
         and then C.From <= C.To - 2
         and then C.At_Unit <= 2 * C.From
         and then Word_Lists.Is_Valid (Words)
         and then Words.Count <= C.From,
     Post => Word_Lists.Is_Valid (Words) and then Words.Count in Words.Count'Old .. C.To
   is
      K                 : Positive := C.From + 3;  --  behind the dashes, in Text
      U                 : Natural := C.At_Unit + 2;
      Start, Start_Unit : Natural;
      Size              : Natural;
   begin
      while K <= C.To loop
         pragma Loop_Invariant (K > C.From and then U <= 2 * K);
         pragma Loop_Invariant (Word_Lists.Is_Valid (Words));
         pragma Loop_Invariant (Words.Count in Words.Count'Loop_Entry .. Integer'Min (K - 1, C.To));
         pragma Loop_Variant (Increases => K);
         Size := Space_At (Text, K);
         if Size > 0 then
            K := K + Size;
            U := U + 1;  --  white space has one unit
         else
            Start := K;
            Start_Unit := U;
            loop
               U := U + Units (Text (K));
               K := K + 1;
               pragma Loop_Invariant (K in Start + 1 .. C.To + 1 and then U in Start_Unit .. 2 * K);
               pragma Loop_Variant (Increases => K);
               exit when K > C.To or else Space_At (Text, K) > 0;
            end loop;
            Word_Lists.Append
              (Words, (Start - 1, K - 1, Start_Unit, U - Start_Unit, Is_List_Mark (Text (Start .. K - 1))));
         end if;
      end loop;
   end Read_Words;

   procedure Read (S : Source; L : Slice; Result : in out Prose) is
      From : Natural;
   begin
      Word_Lists.Clear (Result.Words);
      Paragraph_Lists.Clear (Result.List);
      for I in L.First .. L.Last - 1 loop
         pragma Loop_Invariant (Is_Valid (Result) and then Result.List.Count <= I - L.First);
         pragma Loop_Invariant (if I > L.First then Result.List.Count > 0);
         pragma Loop_Invariant (Result.Words.Count <= S.Comments.Data (I).From);
         pragma Loop_Invariant
           (for all J in 0 .. Result.List.Count - 1 =>
              Result.List.Data (J).First <= Result.List.Data (J).Last
                and then Result.List.Data (J).Last <= Result.Words.Count
                and then Result.List.Data (J).Comment in L.First .. L.Last - 1);
         From := Result.Words.Count;
         if not S.Comments.Data (I).Verbatim then
            Read_Words (S.Text.all, S.Comments.Data (I), Result.Words);
         end if;

         --  What is not verbatim has a word; see Tokens.
         if From < Result.Words.Count
              and then Result.List.Count > 0
              and then not S.Comments.Data (I).Blank
              and then Result.List.Data (Result.List.Count - 1).Last > Result.List.Data (Result.List.Count - 1).First
              and then not Result.Words.Data (From).Is_Mark
         then
            Result.List.Data (Result.List.Count - 1).Last := Result.Words.Count;
         else
            Paragraph_Lists.Append (Result.List, (From, Result.Words.Count, I, S.Comments.Data (I).Blank));
         end if;
      end loop;
   end Read;

end Paragraphs;
