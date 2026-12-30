--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

package body Documents is

   Waiting : Part_Lists.List;  --  collected, but not in a node yet

   --  The nodes without parts that every document needs, in the order in which Reset makes them. The first node is
   --  Nothing.
   Hard_Node       : constant Node := 1;
   Empty_Line_Node : constant Node := 2;
   Line_Node       : constant Node := 3;
   Space_Node      : constant Node := 4;

   function New_Node (D : Description) return Node is
   begin
      Descriptions.Append (Nodes, D);
      return Nodes.Count - 1;
   end New_Node;

   procedure Reset is
      Ignored : Node;
      Break   : constant Reach := (0, True);
      Hard    : constant Description :=
        (Kind        => Line,
         Is_Hard     => True,
         Broken      => True,
         Can_Break   => True,
         Width       => Endless,
         First       => Break,
         When_Broken => Break,
         When_Flat   => Break,
         others      => <>);
   begin
      Descriptions.Clear (Nodes);
      Part_Lists.Clear (Parts);
      Part_Lists.Clear (Waiting);
      Ignored := New_Node ((others => <>));
      Ignored := New_Node (Hard);
      Ignored := New_Node ((Hard with delta Is_Blank => True));
      Ignored :=
        New_Node
          ((Kind        => Line,
            Can_Break   => True,
            Width       => 1,
            First       => Break,
            When_Broken => Break,
            When_Flat   => (1, False),
            others      => <>));
      Ignored :=
        New_Node
          ((Kind        => Space,
            Width       => 1,
            First       => (1, False),
            When_Broken => (1, False),
            When_Flat   => (1, False),
            others      => <>));
   end Reset;

   function Hard_Line return Node is (Hard_Node);
   function Blank_Line return Node is (Empty_Line_Node);
   function May_Break return Node is (Line_Node);
   function Blank return Node is (Space_Node);

   function Token (K, Length : Natural) return Node is
     (New_Node
        ((Kind => Atom,
          A => K,
          Is_Solid => True,
          Width => Length,
          First | When_Broken | When_Flat => (Length, False),
          others => <>)));

   function Comments (First, Last : Natural; Own : Boolean) return Node is
     (New_Node
        ((Kind => Notes,
          A => First,
          B => Last,
          Is_Own => Own,
          Broken => Own,
          Ends_In_Comment => True,
          Is_Solid => True,
          Width => (if Own then Endless else 0),
          First | When_Broken | When_Flat => (0, True),
          others => <>)));

   function Pad (N : Natural; Always : Boolean := False) return Node is
     (New_Node
        ((Kind        => Padding,
          A           => N,
          Always      => Always,
          Width       => (if Always then N else 0),
          When_Broken => (N, False),
          When_Flat   => ((if Always then N else 0), False),
          others      => <>)));

   --  A node over Parts (A .. B - 1), seen as a sequence. Each Reach goes on through the parts until one of them has a
   --  possible break. The second loop goes from the end to the beginning, because a comment matters only if something
   --  solid is behind it.
   function Sum (A, B : Natural) return Description is
      D      : Description := (A => A, B => B, others => <>);
      Behind : Boolean := False;  --  is something solid behind this part?

      procedure Go_On (R : in out Reach; X : Reach) is
      begin
         if not R.Stops then
            R := (Add (R.Width, X.Width), X.Stops);
         end if;
      end Go_On;
   begin
      for I in A .. B - 1 loop
         declare
            X : Description renames Nodes.Data (Parts.Data (I));
         begin
            D.Broken := D.Broken or else X.Broken;
            D.Is_Solid := D.Is_Solid or else X.Is_Solid;
            D.Can_Break := D.Can_Break or else X.Can_Break;
            D.Inner := Add (D.Inner, X.Width);
            Go_On (D.First, X.First);
            Go_On (D.When_Broken, X.When_Broken);
            Go_On (D.When_Flat, X.When_Flat);
         end;
      end loop;
      for I in reverse A .. B - 1 loop
         declare
            X : Description renames Nodes.Data (Parts.Data (I));
         begin
            if X.Is_Solid then
               --  A comment that merely ends the whole does not break it.
               if not Behind then
                  D.Ends_In_Comment := X.Ends_In_Comment;
               elsif X.Ends_In_Comment then
                  D.Broken := True;
               end if;
               Behind := True;
            end if;
         end;
      end loop;
      D.Width := D.Inner;
      return D;
   end Sum;

   --  The node of this kind over the parts that D describes as a sequence: what a group, a fill and so on report about
   --  themselves is different.
   function Made (Kind : Kinds; D : Description) return Node is
      R : Description := (D with delta Kind => Kind);
   begin
      if Kind /= Sequence and then D.Broken then
         R.Width := Endless;
      end if;
      case Kind is
         when Group =>
            R.When_Broken := (if D.Broken then D.When_Broken else (D.First.Width, D.First.Stops));
            R.When_Flat := R.When_Broken;
         when Fill =>
            if not D.Broken then
               R.Width := Add (R.Width, Natural'Max (0, D.B - D.A - 1));  --  the blanks between the parts
               R.When_Broken :=
                 ((if D.B > D.A then Nodes.Data (Parts.Data (D.A)).Width else 0), D.B - D.A > 1 or else D.Can_Break);
            end if;
            R.When_Flat := R.When_Broken;
         when others =>
            null;
      end case;
      return New_Node (R);
   end Made;

   function List (L : Node_List) return Node is
      A : constant Natural := Parts.Count;
   begin
      for N of L loop
         Part_Lists.Append (Parts, N);
      end loop;
      return Made (Sequence, Sum (A, Parts.Count));
   end List;

   function "&" (L, R : Node) return Node is (if L = Nothing then R elsif R = Nothing then L else List ([L, R]));

   --  The parts of a sequence become the parts of the node around it, which saves a level.
   function Around (Kind : Kinds; Inside : Node) return Node is
      A : constant Natural := Parts.Count;
   begin
      if Nodes.Data (Inside).Kind = Sequence then
         return Made (Kind, Nodes.Data (Inside));
      else
         Part_Lists.Append (Parts, Inside);
         return Made (Kind, Sum (A, A + 1));
      end if;
   end Around;

   function Indented (By : Natural; Inside : Node) return Node is
   begin
      return N : constant Node := Around (Indent, Inside) do
         Nodes.Data (N).By := By;
      end return;
   end Indented;

   function Aligned (Inside : Node) return Node is (Around (Align, Inside));
   function Grouped (Inside : Node) return Node is (Around (Group, Inside));

   function Choice (Head, Together, Apart : Node; Broken : Boolean) return Node is
      A : constant Natural := Parts.Count;
      D : Description := Nodes.Data (Together);
   begin
      Part_Lists.Append (Parts, Head);
      Part_Lists.Append (Parts, Together);
      Part_Lists.Append (Parts, Apart);
      D.A := A;
      D.B := A + 3;
      D.Broken := Broken;
      D.Ends_In_Comment := False;
      return Made (Either, D);
   end Choice;

   function Mark return Natural is (Waiting.Count);

   procedure Collect (N : Node) is
   begin
      Part_Lists.Append (Waiting, N);
   end Collect;

   function Gathered (Kind : Kinds; From : Natural) return Node is
      A : constant Natural := Parts.Count;
   begin
      for I in From .. Waiting.Count - 1 loop
         Part_Lists.Append (Parts, Waiting.Data (I));
      end loop;
      Waiting.Count := From;
      return Made (Kind, Sum (A, Parts.Count));
   end Gathered;

   function Collected (From : Natural) return Node is (Gathered (Sequence, From));
   function Filled (From : Natural) return Node is (Gathered (Fill, From));

end Documents;
