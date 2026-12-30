--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

package body Text_Edits with SPARK_Mode is

   pragma Suppress (All_Checks);  --  proved to be free of errors
   pragma Unevaluated_Use_Of_Old (Allow);

   Comment_Start : constant String := "--  ";

   procedure Insert (Result : in out Edits; S : String)
   with
     Always_Terminates,
     Pre  => Is_Valid (Result) and then S'Length <= Character_Lists.Max_Count - Result.Inserted.Count,
     Post =>
       Is_Valid (Result)
         and then Result.List.Count = Result.List.Count'Old
         and then Result.Inserted.Count = Result.Inserted.Count'Old + S'Length
   is
   begin
      for I in S'Range loop
         pragma Loop_Invariant (Is_Valid (Result) and then Result.List.Count = Result.List.Count'Loop_Entry);
         pragma Loop_Invariant (Result.Inserted.Count = Result.Inserted.Count'Loop_Entry + (I - S'First));
         Character_Lists.Append (Result.Inserted, S (I));
      end loop;
   end Insert;

   procedure Insert (Result : in out Edits; C : Character; Times : Natural)
   with
     Always_Terminates,
     Pre  => Is_Valid (Result) and then Times <= Character_Lists.Max_Count - Result.Inserted.Count,
     Post =>
       Is_Valid (Result)
         and then Result.List.Count = Result.List.Count'Old
         and then Result.Inserted.Count = Result.Inserted.Count'Old + Times
   is
   begin
      for I in 1 .. Times loop
         pragma Loop_Invariant (Is_Valid (Result) and then Result.List.Count = Result.List.Count'Loop_Entry);
         pragma Loop_Invariant (Result.Inserted.Count = Result.Inserted.Count'Loop_Entry + (I - 1));
         Character_Lists.Append (Result.Inserted, C);
      end loop;
   end Insert;

   --  An edit whose characters have just been inserted, from Start on
   procedure Add (Result : in out Edits; From, To : Place; Start : Natural)
   with
     Always_Terminates,
     Pre  =>
       Is_Valid (Result) and then Result.List.Count < Edit_Lists.Max_Count and then Start <= Result.Inserted.Count,
     Post => Is_Valid (Result)
   is
   begin
      Edit_Lists.Append
        (Result.List, (From.Byte, To.Byte, From.Unit, To.Unit, Start, Result.Inserted.Count - Start));
   end Add;

   procedure Replace_White_Space
     (Text : String; From, To : Place; Wanted : White_Space; Keep : Integer; Result : in out Edits)
   is
      Length  : constant Natural :=
        Wanted.Breaks + Wanted.Blanks + (if Wanted.Dashes then Comment_Start'Length else 0);
      Start   : constant Natural := Result.Inserted.Count;
      Is_Same : constant Boolean :=
        To.Byte - From.Byte = Length
          and then (for all I in 1 .. Wanted.Breaks => Text (From.Byte + I) = ASCII.LF)
          and then (for all I in Wanted.Breaks + 1 .. Wanted.Breaks + Wanted.Blanks => Text (From.Byte + I) = ' ')
          and then (not Wanted.Dashes or else Text (To.Byte - 3 .. To.Byte) = Comment_Start);
   begin
      if Is_Same
           or else (Keep >= From.Unit
                      and then Keep < To.Unit
                      and then (for some I in From.Byte + 1 .. To.Byte => Text (I) = ASCII.LF))
      then
         return;
      end if;
      Insert (Result, ASCII.LF, Wanted.Breaks);
      Insert (Result, ' ', Wanted.Blanks);
      if Wanted.Dashes then
         Insert (Result, Comment_Start);
      end if;
      Add (Result, From, To, Start);
   end Replace_White_Space;

   procedure Replace_Keyword (Text : String; From, To : Place; W : Keywords; Result : in out Edits) is
      Start : constant Natural := Result.Inserted.Count;
   begin
      if Text (From.Byte + 1 .. To.Byte) /= Image (W) then
         Insert (Result, Image (W));
         Add (Result, From, To, Start);
      end if;
   end Replace_Keyword;

end Text_Edits;
