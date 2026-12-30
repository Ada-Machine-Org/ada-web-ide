--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Strings.Fixed;
with Ada.Strings.Unbounded;
with Listings;
with Long_Texts;
with Program_Image;

package body Printouts is

   use Ada.Strings.Fixed, Ada.Strings.Unbounded;
   use type Program_Image.Word;

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   function Image
     (Listing : JSON.Value; Title, Board : String; Size : Natural; First : JSON.Number; Sources : JSON.Value) return String
   is
      Rows   : constant JSON.Value := Listing.Get ("rows");
      Groups : constant JSON.Value := Listing.Get ("groups");
      Places : constant JSON.Value := Listing.Get ("places");
      Files  : constant JSON.Value := Listing.Get ("files");

      Out_Text : Unbounded_String;
      Count    : Natural := 0;                              --  of the instructions
      Wide     : Natural := 0;                              --  of the longest row's bytes

      --  Eight digits
      function Hex (N : JSON.Number) return String is
         Digit : constant String := "0123456789abcdef";
         Rest  : Program_Image.Word := Program_Image.Word (N);
      begin
         return S : String (1 .. 8) do
            for C of reverse S loop
               C := Digit (Natural (Rest mod 16) + 1);
               Rest := Rest / 16;
            end loop;
         end return;
      end Hex;

      function Image (N : Natural) return String is (Trim (N'Image, Ada.Strings.Left));

      --  2 bytes, 1 byte
      function Counted (N : Natural; What : String) return String is
        (Image (N) & " " & What & (if N = 1 then "" else "s"));

      --  Fills the line that begins at From in Out_Text with blanks, up to Width.
      procedure Fill (From, Width : Natural) is
      begin
         Append (Out_Text, String'(Integer'Max (0, From + Width - 1 - Length (Out_Text)) * ' '));
      end Fill;

      --  Lines -------------------------------------------------------------------------------------------------------

      --  The lines of one source: where each begins. Kept for the next question, which mostly is about the same source.
      Known  : Natural := 0;                                --  index in Sources
      Starts : Listings.Number_Vectors.Vector;                --  from index 0 on

      --  A line without the blanks around it, "" if it is not known
      function Line_Of (File : String; Line : Positive) return String is
         S : Natural := 0;
      begin
         for I in 1 .. Sources.Length loop
            if Sources.Item (I).Str ("name") = File then
               S := I;
            end if;
         end loop;
         if S = 0 then
            return "";
         end if;
         declare
            Text : constant String := Sources.Item (S).Str ("text");
            A, B : Integer;
         begin
            if S /= Known then
               Known := S;
               Starts.Clear;
               Starts.Append (Text'First);
               for I in Text'Range loop
                  if Text (I) = ASCII.LF then
                     Starts.Append (I + 1);
                  end if;
               end loop;
            end if;
            if Line - 1 > Starts.Last_Index then
               return "";
            end if;
            A := Starts (Line - 1);
            B := (if Line - 1 = Starts.Last_Index then Text'Last else Starts (Line) - 1);
            while A <= B and then Text (A) in ' ' | ASCII.HT | ASCII.CR | ASCII.LF loop
               A := A + 1;
            end loop;
            while B >= A and then Text (B) in ' ' | ASCII.HT | ASCII.CR | ASCII.LF loop
               B := B - 1;
            end loop;
            return Text (A .. B);
         end;
      end Line_Of;

      --  The part of a path behind its folders
      function Base (Path : String) return String is
      begin
         for I in reverse Path'Range loop
            if Path (I) = '/' then
               return Path (I + 1 .. Path'Last);
            end if;
         end loop;
         return Path;
      end Base;

      procedure Put_Head (Group : JSON.Value) is
         Chain : constant JSON.Value := Group.Get ("chain");
         Place : JSON.Value;
      begin
         if Group.Bool ("data") then
            Append (Out_Text, "; data");
         elsif Chain.Length = 0 then
            Append (Out_Text, "; no source line");
         else
            Place := Places.Item (Chain.Item (1).Int + 1);
            if Place.Has ("line") then
               declare
                  File : constant String := Files.Item (Place.Int ("file") + 1).Str;
                  Line : constant Positive := Place.Int ("line");
                  Text : constant String := Line_Of (File, Line);
               begin
                  Append (Out_Text, "; " & Base (File) & ":" & Image (Line));
                  if Text'Length > 0 then
                     Append (Out_Text, "  ");
                     Append (Out_Text, Text);
                  end if;
               end;
            else
               Append (Out_Text, "; no single source line");
            end if;
         end if;
         if Group.Has ("through") then
            Append (Out_Text, "  (inlined: " & Group.Str ("through") & ")");
         end if;
         Append (Out_Text, ASCII.LF);
      end Put_Head;

      procedure Put_Row (Row : JSON.Value) is
         From     : constant Positive := Length (Out_Text) + 1;
         Operands : constant String := Row.Str ("operands");
      begin
         Append (Out_Text, Hex (Row.Get ("at").Num) & "  " & Row.Str ("bytes"));
         Fill (From, 10 + Wide + 2);
         Append (Out_Text, Row.Str ("name"));
         if Operands'Length > 0 then
            Append (Out_Text, " ");
            Fill (From, 10 + Wide + 2 + 8);
            Append (Out_Text, Operands);
         end if;
         if Row.Has ("note") then
            Fill (From, 10 + Wide + 35);
            Append (Out_Text, "  ; " & Row.Str ("note"));
         end if;
         Append (Out_Text, ASCII.LF);
      end Put_Row;
   begin
      for I in 1 .. Rows.Length loop
         Wide := Natural'Max (Wide, Rows.Item (I).Str ("bytes")'Length);
         Count := Count + (if Rows.Item (I).Bool ("data") then 0 else 1);
      end loop;
      Append
        (Out_Text,
         Title & " on " & Board & ": " & Counted (Count, "instruction") & ", " & Counted (Size, "byte") & " from 0x" & Hex (First)
           & ASCII.LF);
      for G in 1 .. Groups.Length loop
         Append (Out_Text, ASCII.LF);
         Put_Head (Groups.Item (G));
         for I in Groups.Item (G).Int ("first") .. Groups.Item (G).Int ("last") loop
            Put_Row (Rows.Item (I + 1));
         end loop;
      end loop;
      return To_String (Out_Text);
   end Image;

end Printouts;
