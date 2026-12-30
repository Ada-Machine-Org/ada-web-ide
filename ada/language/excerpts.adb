--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Tokens;
use Tokens;

package body Excerpts is
   use Model, Syntax;

   package Characters renames Layout.Character_Lists;

   --  Only used during Declaration_Of; they are here so that their memory is used again.
   Draft : Characters.List;  --  the text that is laid out
   Small : Syntax.Tree;  --  its tree
   Edits : Layout.Edits;

   procedure Declaration_Of
     (T : Syntax.Tree; U : Model.Declarations_Of_Unit; S : Natural; Width : Integer; Result : in out Excerpt)
   is
      Source : Tokens.Source renames T.Source;
      X      : Symbol renames U.Symbols.Data (S);
      Size   : constant Natural := Count (Source);

      function V (K : Integer) return Words is (Word_At (Source, K));

      --------------------------------
      --  Collecting the small text --
      --------------------------------

      procedure Add (Text : String) is
      begin
         if Draft.Count > 0 then
            Characters.Append (Draft, ' ');
         end if;
         for C of Text loop
            Characters.Append (Draft, C);
         end loop;
      end Add;

      --  Copies tokens A .. B - 1 and the comments between them.
      procedure Copy (A, B : Integer) is
         Last : constant Integer := Integer'Min (B, Size) - 1;
      begin
         if A in 0 .. Last then
            Add (Source.Text (Source.List.Data (A).From + 1 .. Source.List.Data (Last).To));
            for K in A .. Last loop
               Number_Lists.Append (Result.Origin, K);
            end loop;
         end if;
      end Copy;

      --  The first of these words from K on, outside parentheses; the closing parenthesis around K ends the search
      function Next (K : Integer; Set : Word_Set) return Integer is
         N : Integer := K;
      begin
         while N < Size and then not Set (V (N)) and then V (N) not in Close_Paren | Close_Bracket loop
            N := (if V (N) in Open_Paren | Open_Bracket then Integer'Max (N, Source.List.Data (N).Match) else N) + 1;
         end loop;
         return Integer'Min (N, Size);
      end Next;

      --  Words that make the small text complete for the parser or the layout, but are not shown
      procedure Hide (Text : String) is
      begin
         Add (Text);
      end Hide;

      --  A name that is declared like an object. Of `A, B : T := E` the other names are left out.
      procedure Copy_Object is
         Is_Item  : constant Boolean := X.Item > 0 and then T.Items.Data (X.Item).Kind in Plain | Formal;
         Colon_At : Integer := X.Tok + 1;
         Last     : Integer;
      begin
         while V (Colon_At) = Comma loop
            Colon_At := Colon_At + 2;
         end loop;
         Last := Next (Colon_At, [Semicolon | K_Do => True, others => False]);
         Copy (X.Tok, X.Tok + 1);
         Copy (Colon_At, (if Is_Item and then V (Last) = Semicolon then Last + 1 else Last));
      end Copy_Object;

      --  A task or protected unit without its private part
      procedure Copy_Concurrent (I : Item) is
         P : Natural := I.Parts;
      begin
         while P /= 0 loop
            if not T.Parts.Data (P).Is_List and then V (T.Parts.Data (P).Line.First) = K_Private then
               Copy (I.A, T.Parts.Data (P).Line.First);
               if T.Parts.Data (I.Last_Part).Closes then
                  Copy (T.Parts.Data (I.Last_Part).Line.First, T.Parts.Data (I.Last_Part).Line.Last);
               end if;
               return;
            end if;
            P := T.Parts.Data (P).Next;
         end loop;
         Copy (I.A, I.B);
      end Copy_Concurrent;

      procedure Copy_Item (I : Item) is
         First : constant Integer := (if I.Is_Generic then I.Generic_At else I.A);
      begin
         case I.Kind is
            when Package_Spec | Package_Body =>
               Copy (First, I.Name.Last);
               Hide ("is end;");
            when Subprogram_Body | Entry_Body | Task_Body | Protected_Body =>
               Copy (First, (if I.Is_At >= 0 then I.Is_At else X.Tok + 1));
               Hide ("is");
            when Task_Unit | Protected_Unit =>
               Copy_Concurrent (I);
            when others =>
               Copy (First, I.B);
         end case;
      end Copy_Item;

      procedure Copy_Symbol is
         For_At : constant Integer :=
           (if V (X.Tok - 1) = K_For then X.Tok - 1 elsif V (X.Tok - 2) = K_For then X.Tok - 2 else Model.None);
      begin
         case X.Kind is
            when Literal =>
               Copy (X.Tok, X.Tok + 1);
               Add (":");
               Number_Lists.Append (Result.Origin, Model.None);
               if X.Of_Type >= 0 then
                  Copy (U.Symbols.Data (X.Of_Type).Tok, U.Symbols.Data (X.Of_Type).Tok + 1);
               end if;
            when Label_Symbol =>
               if V (X.Tok - 1) = Open_Label then
                  Copy (X.Tok - 1, X.Tok + 2);
               elsif X.Item > 0 and then T.Items.Data (X.Item).Head.First >= 0 then
                  Copy (T.Items.Data (X.Item).Head.First, T.Items.Data (X.Item).Head.Last);
               else
                  Copy (X.Tok, X.Tok + 3);  --  A : declare
               end if;
            when Object | Parameter | Component | Exception_Symbol =>
               if X.Is_Handler then
                  Copy (X.Tok - 1, Next (X.Tok, [Arrow => True, others => False]));
               elsif X.Is_Loop and then For_At /= Model.None then
                  Copy (For_At, Next (X.Tok, [K_Loop | Arrow | Semicolon | Comma => True, others => False]));
                  Hide ("loop");
               else
                  Copy_Object;
               end if;
            when others =>
               if X.Item > 0 then
                  Copy_Item (T.Items.Data (X.Item));
               else
                  Copy (X.Tok, X.Tok + 1);
               end if;
         end case;
      end Copy_Symbol;

      procedure Parse_Draft is
         Text : String (1 .. Draft.Count) with Import, Address => Draft.Data (0)'Address;
      begin
         Syntax.Parse (Small, Text);
      end Parse_Draft;

      --  Makes one line of all tokens; the tree is then one that Layout can take, as long as parentheses match
      procedure Take_As_Line is
         Text : String (1 .. Draft.Count) with Import, Address => Draft.Data (0)'Address;
      begin
         Tokens.Read (Small.Source, Text);
         Item_Lists.Clear (Small.Items);
         Part_Lists.Clear (Small.Parts);
         Item_Lists.Append (Small.Items, (others => <>));
         Item_Lists.Append
           (Small.Items, (Kind => Plain, A => 0, B => Count (Small.Source), Parts | Last_Part => 1, others => <>));
         Part_Lists.Append (Small.Parts, (others => <>));
         Part_Lists.Append (Small.Parts, (Line => (0, Count (Small.Source)), others => <>));
         Small.First := 1;
      end Take_As_Line;

      Shown, Stop, At_Byte : Natural;
   begin
      Characters.Clear (Result.Text);
      Number_Lists.Clear (Result.Origin);
      Characters.Clear (Draft);
      Copy_Symbol;
      Shown := Result.Origin.Count;
      if Shown = 0 then
         return;
      end if;
      Parse_Draft;
      if not Layout.Can_Format (Small) then
         Take_As_Line;
      end if;
      if Layout.Can_Format (Small) and then Small.Source.Unpaired < 0 and then Small.Source.Too_Deep < 0 then
         Layout.Format (Small, Width, -1, Edits);
      else
         Layout.Edit_Lists.Clear (Edits.List);
      end if;
      if Count (Small.Source) < Shown then
         Number_Lists.Clear (Result.Origin);
         Shown := Count (Small.Source);
      end if;
      --  The edits up to the last token that is shown
      Stop := (if Shown = 0 then Draft.Count else Small.Source.List.Data (Shown - 1).To);
      At_Byte := 0;
      for I in 0 .. Edits.List.Count - 1 loop
         declare
            E : Layout.Edit renames Edits.List.Data (I);
         begin
            exit when E.From >= Stop;
            for K in At_Byte .. E.From - 1 loop
               Characters.Append (Result.Text, Draft.Data (K));
            end loop;
            for K in E.Text .. E.Text + E.Length - 1 loop
               Characters.Append (Result.Text, Edits.Inserted.Data (K));
            end loop;
            At_Byte := E.To;
         end;
      end loop;
      for K in At_Byte .. Stop - 1 loop
         Characters.Append (Result.Text, Draft.Data (K));
      end loop;
   end Declaration_Of;

end Excerpts;
