--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

with Ada.Containers.Indefinite_Hashed_Maps;
with Ada.Exceptions;
with Ada.Strings.Hash;
with Ada.Unchecked_Deallocation;
with Differences;
with JSON.Wire;
with Long_Texts;

package body Merging is

   function "&" (Left, Right : String) return String renames Long_Texts."&";
   function "&" (Left : String; Right : Character) return String renames Long_Texts."&";
   function "&" (Left : Character; Right : String) return String renames Long_Texts."&";

   use type Ada.Containers.Count_Type;
   use type Interfaces.Unsigned_64;
   use type JSON.Kinds;
   use type JSON.Value;

   procedure Free is new Ada.Unchecked_Deallocation (Document, Document_Access);

   function Bit (P : Person) return Interfaces.Unsigned_64 is (Interfaces.Shift_Left (1, P));

   --  See Stamp
   function Clock_Of (S : Stamp) return Natural is (S / 64);
   function To_Stamp (Clock : Positive; Who : Person) return Stamp is (Clock * 64 + Who);

   --  What a change would add
   type Counts is record
      Atoms, Bytes, Docs : Natural := 0;
   end record;

   procedure Need (Condition : Boolean; Message : String) is
   begin
      if not Condition then
         raise Refused with Message;
      end if;
   end Need;

   ------------
   -- Checks --
   ------------

   --  An atom, if it keeps the rules for its kind; the kinds are explained in the specification. Tabs are allowed in
   --  whole lines of comments only, other control characters nowhere.
   function To_Atom (Kind, Text : String; Lines, Indent : Integer) return Atom is
   begin
      Need (Kind'Length = 1 and then Kind (Kind'First) in 't' | 'b' | 'w' | 'o' | 'i' | 'a' | 'v' | 'n' | 'q',
            "unknown kind of atom");
      Need (Text'Length <= Max_Text, "a line or name is too long to be shared");
      Need (Lines in 0 .. 2 and then Indent in 0 .. 1_000, "impossible layout");
      Need (Text'Length > 0 xor Kind (Kind'First) in 'b' | 'o' | 'i' | 'a', "an atom without text, or a mark with one");
      for C of Text loop
         Need ((C >= ' ' and then C /= ASCII.DEL) or else (C = ASCII.HT and then Kind (Kind'First) in 'v' | 'n' | 'q'),
               "control characters in the text");
      end loop;
      Need (Kind (Kind'First) not in 'v' | 'n' | 'q'
            or else (Text'Length >= 2 and then Text (Text'First .. Text'First + 1) = "--"), "a comment that is none");
      Need (Kind (Kind'First) /= 'w' or else (for all C of Text => C /= ' '), "a word with a blank");
      return (Kind (Kind'First), To_Unbounded_String (Text), Lines, Indent);
   end To_Atom;

   function To_Atom (V : JSON.Value) return Atom is
     (To_Atom (V.Item (1).Str, V.Item (2).Str, V.Item (3).Int, V.Item (4).Int));

   --  Last character of the unit's name in a document's name: climate.alarm#body, board@pico#spec
   function Name_End (Name : String) return Natural is
   begin
      for I in Name'Range loop
         if Name (I) in '@' | '#' then
            return I - 1;
         end if;
      end loop;
      return Name'Last;
   end Name_End;

   --  Bytes from 128 on belong to letters outside ASCII and are let through as they are.
   procedure Check_Name (Name : String) is
      Last : constant Natural := Name_End (Name);
      Hash : Natural := 0;
      Before : Character := '.';
   begin
      Need (Name'Length in 6 .. 200, "a document's name is too long or too short");
      for I in Name'First .. Last loop
         Need (Name (I) in 'a' .. 'z' | '0' .. '9' | '_' | '.' | Character'Val (128) .. Character'Val (255)
               and then (Before /= '.' or else Name (I) not in '0' .. '9' | '_' | '.'), "not a package name");
         Before := Name (I);
      end loop;
      Need (Last >= Name'First and then Before /= '.', "not a package name");
      for I in Last + 1 .. Name'Last loop
         if Name (I) = '#' then
            Hash := I;
            exit;
         end if;
         Need ((I = Last + 1 and then Name (I) = '@')
               or else (I > Last + 1 and then Name (I) in 'a' .. 'z' | '0' .. '9' | '_'), "not a board");
      end loop;
      Need (Hash > 0 and then Hash /= Last + 2 and then Name (Hash .. Name'Last) in "#spec" | "#body",
            "neither spec nor body");
   end Check_Name;

   procedure Check_Settings (S : JSON.Value) is
      procedure Check_List (Name : String) is
         List : constant JSON.Value := S.Get (Name);
      begin
         Need (List.Kind = JSON.Array_Kind and then List.Length <= 200, "impossible settings");
         for I in 1 .. List.Length loop
            Need (List.Item (I).Str'Length in 1 .. 100
                  and then (for all C of String'(List.Item (I).Str) => C in 'a' .. 'z' | '0' .. '9' | '_' | '-'),
                    "impossible settings");
         end loop;
      end Check_List;
   begin
      Need (S.Kind = JSON.Object_Kind
            and then S.Length = 4 + Boolean'Pos (S.Has ("lock")) + Boolean'Pos (S.Has ("ci")), "impossible settings");
      if S.Has ("ci") then                                  --  see Scripts in ada/delivery: nothing else may get in
         declare
            Files : constant JSON.Value := S.Get ("ci");
         begin
            Need (Files.Kind = JSON.Object_Kind, "impossible settings");
            for I in 1 .. Files.Length loop
               Need (Files.Name (I) in ".github/workflows/ada-machine.yml" | ".gitlab-ci.yml"
                     | ".forgejo/workflows/ada-machine.yml" | ".gitea/workflows/ada-machine.yml", "not a CI file");
               Need (Files.Item (I).Str'Length <= Max_File, "a CI file is too long to be shared");
            end loop;
         end;
      end if;
      if S.Has ("lock") then                                --  the page looks at these releases before it uses one
         Need (S.Get ("lock").Kind = JSON.Array_Kind and then S.Get ("lock").Length <= 200
               and then JSON.Wire.Size (S.Get ("lock")) <= 400_000, "impossible settings");
      end if;
      Need (S.Str ("name")'Length in 1 .. 200
            and then S.Str ("name") (1) in 'A' .. 'Z' | 'a' .. 'z' | Character'Val (128) .. Character'Val (255)
            and then (for all C of String'(S.Str ("name")) => C in 'A' .. 'Z' | 'a' .. 'z' | '0' .. '9' | '_'
                      | Character'Val (128) .. Character'Val (255)), "impossible project name");
      Need (S.Str ("profile")'Length in 1 .. 100, "impossible runtime");
      Check_List ("targets");
      Check_List ("crates");
      Need (S.Get ("targets").Length > 0, "no target");
   end Check_Settings;

   function Checked_Stamp (V : JSON.Value) return Stamp is
      N : constant Integer := V.Int;
   begin
      Need (N >= 64 and then N mod 64 /= 0, "impossible stamp");
      return N;
   end Checked_Stamp;

   function Checked_Flag (V : JSON.Value) return Boolean is
      N : constant Integer := V.Int;
   begin
      Need (N in 0 .. 1, "neither yes nor no");
      return N = 1;
   end Checked_Flag;

   --  Marks are a set of persons, one bit each. In JSON they are a list.
   function Marks_Of (V : JSON.Value) return Interfaces.Unsigned_64 is
   begin
      return M : Interfaces.Unsigned_64 := 0 do
         for I in 1 .. V.Length loop
            Need (V.Item (I).Int in Person, "unknown person");
            M := M or Bit (V.Item (I).Int);
         end loop;
      end return;
   end Marks_Of;

   function Marks_List (M : Interfaces.Unsigned_64) return JSON.Value is
   begin
      return L : constant JSON.Value := JSON.New_Array do
         for P in Person loop
            if (M and Bit (P)) /= 0 then
               L.Append (JSON."+" (P));
            end if;
         end loop;
      end return;
   end Marks_List;

   function Fits (Args : JSON.Value) return JSON.Value is
   begin
      if Args.Has ("name") then
         Check_Name (Args.Str ("name"));
      end if;
      if Args.Has ("settings") then
         Check_Settings (Args.Get ("settings"));
      end if;
      if Args.Has ("atoms") then
         for I in 1 .. Args.Get ("atoms").Length loop
            declare
               Ignored : constant Atom := To_Atom (Args.Get ("atoms").Item (I));
            begin
               null;
            end;
         end loop;
      end if;
      return JSON.Null_Value;
   exception
      when E : Refused =>
         return JSON."+" (Ada.Exceptions.Exception_Message (E));
   end Fits;

   ---------------
   -- Documents --
   ---------------

   function Find (R : Replica; Id : Integer) return Document_Access is
   begin
      for D of R.Docs loop
         if D.Id = Id then
            return D;
         end if;
      end loop;
      return null;
   end Find;

   --  Like Find, but Refused if there is none
   function Known (R : Replica; Id : Integer) return Document_Access is
      D : constant Document_Access := Find (R, Id);
   begin
      Need (D /= null, "no such document");
      return D;
   end Known;

   --  Frees all documents. Me stays.
   procedure Clear (R : in out Replica) is
   begin
      for D of R.Docs loop
         Free (D);
      end loop;
      R.Docs.Clear;
      R.Waiting.Clear;
      R.Undo_Steps.Clear;
      R.Redo_Steps.Clear;
      R.Settings := JSON.Null_Value;
      R.Set_At := 0;
      R.Clock := 0;
      R.Seen := [others => 0];
      R.Last_Clock := [others => 0];
      R.May_Edit := [others => False];
      R.Atoms := 0;
      R.Bytes := 0;
   end Clear;

   procedure Start (R : in out Replica; Me : Person) is
   begin
      Clear (R);
      R.Me := Me;
   end Start;

   --  Such an atom yields to what goes on with the line above it, see All_Yield.
   function Starts_Line (A : Atom) return Boolean is (A.Lines > 0 or else A.Kind in 'b' | 'o' | 'i' | 'v' | 'n');

   --  Put an element behind another one. What others have put there before stays in front of it if it comes first in
   --  the order. All that was inserted behind an atom, directly or not, follows it without gaps; so whole such groups
   --  are passed.
   --
   --  In other words: the atoms are a tree, in which each hangs below the one it was inserted behind. Those below the
   --  same atom are ordered by First, which depends on nothing but the atoms, and the document is the tree read from
   --  the top, each atom before those below it. So the order in which atoms arrive does not matter, as long as each
   --  comes after the one it hangs below. Ready and Check_Atom see to that.
   --
   --  Example: behind the c of "b . c", one person types "( e )", and another one starts a new line "new ;". Both hang
   --  below c, but the new line yields. So every copy reads "b . c ( e ) new ;", whoever has the younger stamp.
   procedure Link (D : in out Document; E : Element) is

      --  Does A come before B, both inserted behind the same atom?
      function First (A, B : Element) return Boolean is
        (if A.Yields /= B.Yields then B.Yields else A.Id > B.Id);

      Before : Natural := (if E.Behind = 0 then 0 else D.Index (E.Behind));
      After  : Natural := (if Before = 0 then D.First else D.Elements (Before).Next);
      Passed : Stamp_Maps.Map;                  --  used as a set, as in other places: the 1 means nothing
      New_E  : Element := E;
   begin
      while After /= 0 loop
         declare
            Other : Element renames D.Elements (After);
         begin
            exit when not (if Other.Behind = E.Behind then First (Other, E) else Passed.Contains (Other.Behind));
            Passed.Insert (Other.Id, 1);
            Before := After;
            After := Other.Next;
         end;
      end loop;
      New_E.Next := After;
      D.Elements.Append (New_E);
      D.Index.Insert (E.Id, D.Elements.Last_Index);
      if Before = 0 then
         D.First := D.Elements.Last_Index;
      else
         D.Elements (Before).Next := D.Elements.Last_Index;
      end if;
   end Link;

   --  May a new line behind this atom yield? Not if it would then come after something that is there already.
   --  What was inserted there follows directly, and those that do not yield come first.
   function All_Yield (D : Document; Behind : Stamp) return Boolean is
      I : constant Natural := (if Behind = 0 then D.First else D.Elements (D.Index (Behind)).Next);
   begin
      return I = 0 or else D.Elements (I).Behind /= Behind or else D.Elements (I).Yields;
   end All_Yield;

   --  In the order of the document
   procedure Each_Visible (D : Document; Process : not null access procedure (E : Element)) is
      I : Natural := D.First;
   begin
      while I /= 0 loop
         if D.Elements (I).Marks = 0 then
            Process (D.Elements (I));
         end if;
         I := D.Elements (I).Next;
      end loop;
   end Each_Visible;

   -----------
   -- State --
   -----------

   function State (R : Replica) return JSON.Value is
      S : constant JSON.Value := JSON.New_Object;
      Seen, Docs : constant JSON.Value := JSON.New_Array;
      use JSON;
   begin
      for P in Person loop
         if R.Seen (P) > 0 then
            declare
               L : constant JSON.Value := New_Array;
            begin
               L.Append (+P);
               L.Append (+R.Seen (P));
               L.Append (+R.Last_Clock (P));
               Seen.Append (L);
            end;
         end if;
      end loop;
      for D of R.Docs loop
         declare
            Doc, List : constant JSON.Value := New_Array;
            I : Natural := D.First;
         begin
            while I /= 0 loop
               declare
                  E : Element renames D.Elements (I);
                  L : constant JSON.Value := New_Array;
               begin
                  L.Append (+E.Id);
                  L.Append (+String'(1 => E.Value.Kind));
                  L.Append (+To_String (E.Value.Text));
                  L.Append (+E.Value.Lines);
                  L.Append (+E.Value.Indent);
                  L.Append (+E.Written);
                  L.Append (+E.Behind);
                  L.Append (+Boolean'Pos (E.Yields));
                  if E.Marks /= 0 then
                     L.Append (Marks_List (E.Marks));
                  end if;
                  List.Append (L);
                  I := E.Next;
               end;
            end loop;
            Doc.Append (+D.Id);
            Doc.Append (+To_String (D.Name));
            Doc.Append (+D.Named);
            Doc.Append (Marks_List (D.Marks));
            Doc.Append (List);
            Docs.Append (Doc);
         end;
      end loop;
      S.Set ("clock", R.Clock);
      S.Set ("seen", Seen);
      S.Set ("settings", R.Settings);
      S.Set ("set", R.Set_At);
      S.Set ("docs", Docs);
      return S;
   end State;

   procedure Open (R : in out Replica; State : JSON.Value; Me : Person) is
      Seen : constant JSON.Value := State.Get ("seen");
      Docs : constant JSON.Value := State.Get ("docs");
      Used : Stamp_Maps.Map;                    --  stamps of documents and atoms so far

      --  A stamp occurs once, and not from the future.
      procedure Take (S : Stamp) is
      begin
         Need (not Used.Contains (S) and then Clock_Of (S) <= R.Clock, "a stamp twice, or from the future");
         Used.Insert (S, 1);
      end Take;
   begin
      Clear (R);
      R.Me := Me;
      R.Clock := State.Int ("clock");
      Need (R.Clock in 0 .. Max_Clock and then Docs.Length <= Max_Docs, "impossible state");
      for I in 1 .. Seen.Length loop
         declare
            Who : constant Integer := Seen.Item (I).Item (1).Int;
         begin
            Need (Who in Person and then Seen.Item (I).Item (2).Int > 0
                  and then Seen.Item (I).Item (3).Int in 1 .. R.Clock, "impossible state");
            R.Seen (Who) := Seen.Item (I).Item (2).Int;
            R.Last_Clock (Who) := Seen.Item (I).Item (3).Int;
         end;
      end loop;
      if not State.Get ("settings").Is_Null then
         Check_Settings (State.Get ("settings"));
         R.Settings := State.Get ("settings");
         R.Set_At := State.Int ("set");
         Need (Clock_Of (R.Set_At) <= R.Clock, "impossible state");
      end if;
      for I in 1 .. Docs.Length loop
         declare
            V    : constant JSON.Value := Docs.Item (I);
            List : constant JSON.Value := V.Item (5);
            D    : constant Document_Access := new Document;
         begin
            R.Docs.Append (D);
            D.Id := Checked_Stamp (V.Item (1));
            Take (D.Id);
            Check_Name (V.Item (2).Str);
            D.Name := To_Unbounded_String (V.Item (2).Str);
            D.Named := Checked_Stamp (V.Item (3));
            D.Name_Origin := D.Named;
            Need (Clock_Of (D.Named) <= R.Clock, "impossible state");
            D.Marks := Marks_Of (V.Item (4));
            R.Atoms := R.Atoms + List.Length;
            Need (R.Atoms <= Max_Atoms, "the project is too large to be shared");
            for J in 1 .. List.Length loop
               declare
                  L : constant JSON.Value := List.Item (J);
                  E : Element;
               begin
                  E.Id := Checked_Stamp (L.Item (1));
                  Take (E.Id);
                  E.Value := To_Atom (L.Item (2).Str, L.Item (3).Str, L.Item (4).Int, L.Item (5).Int);
                  E.Written := Checked_Stamp (L.Item (6));
                  E.Origin := E.Written;
                  Need (Clock_Of (E.Written) <= R.Clock, "impossible state");
                  if L.Item (7).Int /= 0 then
                     E.Behind := Checked_Stamp (L.Item (7));

                     --  It comes earlier in the list.
                     Need (D.Index.Contains (E.Behind), "impossible state");
                  end if;
                  E.Yields := Checked_Flag (L.Item (8));
                  if L.Length > 8 then
                     E.Marks := Marks_Of (L.Item (9));
                  end if;
                  if J < List.Length then
                     E.Next := J + 1;
                  end if;
                  R.Bytes := R.Bytes + Length (E.Value.Text);
                  Need (R.Bytes <= Max_Bytes, "the project is too large to be shared");
                  D.Elements.Append (E);
                  D.Index.Insert (E.Id, J);
               end;
            end loop;
            D.First := (if List.Length = 0 then 0 else 1);
         end;
      end loop;
   exception
      when others =>
         --  Half a project is worse than none.
         Clear (R);
         raise;
   end Open;

   -------------
   -- Changes --
   -------------

   --  An operation of a change, after it was checked
   type Operation is record
      Code  : Character;                        --  as in the change, see the specification
      Doc   : Stamp := 0;
      Id    : Stamp := 0;                       --  its own first stamp
      Place : Stamp := 0;                       --  behind this atom, or this atom
      Yields : Boolean := False;
      Atoms : Atom_Vectors.Vector;              --  N, D: the name as Text
      Ids   : Stamp_Vectors.Vector;             --  d, u: the atoms
      Value : JSON.Value;                       --  P: the settings
   end record;
   package Operation_Vectors is new Ada.Containers.Vectors (Positive, Operation);

   --  Every operation looks for its document among all of them (Find).
   function Operation_Work (Docs : Natural) return Work_Count is (1 + Work_Count (Docs) / 16);

   --  An insertion passes at most all elements of its document.
   function Insertion_Work (D : Document_Access; New_Atoms : Natural) return Work_Count is
     ((if D = null then 0 else Work_Count (D.Elements.Length)) + Work_Count (New_Atoms));

   --  A change whose predecessors are here, taken apart and checked against the documents. Nothing is changed yet.
   --  Work is an upper bound for the steps that this and Apply take, above all for finding the places of insertions
   --  (Link). Looking at one document in Find counts as 1/16 of a step. Edit and Undo count in the same way.
   --  Refused if it exceeds Max_Work.
   function Checked (R : Replica; Change : JSON.Value; Work : out Work_Count; Max_Work : Work_Count := Work_Count'Last)
     return Operation_Vectors.Vector is
      Who   : constant Person := Change.Int ("r");
      Clock : Natural := Change.Int ("c");
      Ops   : constant JSON.Value := Change.Get ("o");
      Made  : Stamp_Maps.Map;                   --  atoms this change inserts, each with its document
      New_Docs : Stamp_Maps.Map;                --  documents this change makes, which are not in R yet
      Added : Stamp_Maps.Map;                   --  how many atoms it inserts, for each document
      Sum   : Counts;
      Result : Operation_Vectors.Vector;

      --  A document that exists, or that an earlier operation of this change makes; the same for Check_Atom
      function Doc_Of (V : JSON.Value) return Stamp is
         S : constant Stamp := Checked_Stamp (V);
      begin
         Need (New_Docs.Contains (S) or else Find (R, S) /= null, "no such document");
         return S;
      end Doc_Of;

      procedure Check_Atom (Doc, S : Stamp; D : Document_Access) is         --  D: null if this change makes it
      begin
         Need ((Made.Contains (S) and then Made (S) = Doc) or else (D /= null and then D.Index.Contains (S)),
               "no such atom");
      end Check_Atom;

      function Next_Stamp return Stamp is
      begin
         Need (Clock <= Max_Clock, "the session has become too long; start a new one");
         return S : constant Stamp := To_Stamp (Clock, Who) do
            Clock := Clock + 1;
         end return;
      end Next_Stamp;
   begin
      Need (Ops.Kind = JSON.Array_Kind and then Ops.Length > 0, "an empty change");
      Work := 0;

      --  Stamps have to grow, or copies would disagree about the order. They grow by one, or somebody could use them
      --  up.
      Need (Clock in R.Last_Clock (Who) + 1 .. R.Clock + 1, "impossible stamp");
      for I in 1 .. Ops.Length loop
         Work := Work + Operation_Work (Natural (R.Docs.Length) + Sum.Docs);
         Need (Work <= Max_Work, "too much work in one change");
         declare
            V : constant JSON.Value := Ops.Item (I);
            O : Operation;
         begin
            Need (V.Item (1).Str'Length = 1, "unknown operation");
            O.Code := V.Item (1).Str (1);
            O.Id := Next_Stamp;
            case O.Code is
               when 'i' =>
                  O.Doc := Doc_Of (V.Item (2));
                  if V.Item (3).Int /= 0 then
                     O.Place := Checked_Stamp (V.Item (3));
                     Check_Atom (O.Doc, O.Place, Find (R, O.Doc));
                     Need (O.Place < O.Id, "impossible stamp");
                  end if;
                  Need (V.Item (4).Kind = JSON.Array_Kind and then V.Item (4).Length > 0, "nothing to insert");
                  O.Yields := Checked_Flag (V.Item (5));
                  Sum.Atoms := Sum.Atoms + V.Item (4).Length;
                  Need (R.Atoms + Sum.Atoms <= Max_Atoms, "the session is full");
                  declare
                     So_Far : constant Natural := (if Added.Contains (O.Doc) then Added.Element (O.Doc) else 0);
                     Now    : constant Positive := So_Far + V.Item (4).Length;
                  begin
                     Added.Include (O.Doc, Now);
                     Work := Work + Insertion_Work (Find (R, O.Doc), Now);
                  end;
                  Need (Work <= Max_Work, "too much work in one change");
                  for J in 1 .. V.Item (4).Length loop
                     O.Atoms.Append (To_Atom (V.Item (4).Item (J)));
                     Sum.Bytes := Sum.Bytes + Length (O.Atoms.Last_Element.Text);
                     Made.Insert ((if J = 1 then O.Id else Next_Stamp), O.Doc);
                  end loop;
               when 's' =>
                  O.Doc := Doc_Of (V.Item (2));
                  O.Place := Checked_Stamp (V.Item (3));
                  Check_Atom (O.Doc, O.Place, Find (R, O.Doc));
                  O.Atoms.Append (To_Atom (V.Item (4).Str, V.Item (5).Str, 0, 0));
                  Sum.Bytes := Sum.Bytes + Length (O.Atoms.Last_Element.Text);
               when 'd' | 'u' =>
                  O.Doc := Doc_Of (V.Item (2));
                  Need (V.Item (3).Kind = JSON.Array_Kind and then V.Item (3).Length > 0, "nothing to delete");
                  Work := Work + Work_Count (V.Item (3).Length);
                  Need (Work <= Max_Work, "too much work in one change");
                  declare
                     D : constant Document_Access := Find (R, O.Doc);
                  begin
                     for J in 1 .. V.Item (3).Length loop
                        O.Ids.Append (Checked_Stamp (V.Item (3).Item (J)));
                        Check_Atom (O.Doc, O.Ids.Last_Element, D);
                     end loop;
                  end;
               when 'D' =>
                  Check_Name (V.Item (2).Str);
                  O.Atoms.Append (Atom'(Text => To_Unbounded_String (V.Item (2).Str), others => <>));
                  Sum.Docs := Sum.Docs + 1;
                  Need (Natural (R.Docs.Length) + Sum.Docs <= Max_Docs, "too many packages for a session");
                  New_Docs.Insert (O.Id, 1);
               when 'X' | 'Y' =>
                  O.Doc := Doc_Of (V.Item (2));
               when 'N' =>
                  O.Doc := Doc_Of (V.Item (2));
                  Check_Name (V.Item (3).Str);
                  O.Atoms.Append (Atom'(Text => To_Unbounded_String (V.Item (3).Str), others => <>));
               when 'P' =>
                  Need (Who = Host, "only the host changes the project settings");
                  Check_Settings (V.Item (2));
                  O.Value := V.Item (2);
               when others =>
                  raise Refused with "unknown operation";
            end case;
            Need (R.Bytes + Sum.Bytes <= Max_Bytes, "the session is full");
            Result.Append (O);
         end;
      end loop;
      return Result;
   end Checked;

   --  What Apply did, added up over all changes that one call applies
   type Outcome is record
      Applied   : Natural := 0;
      Docs      : Stamp_Vectors.Vector;
      Structure : Boolean := False;             --  documents came, went or have another name
      Settings  : Boolean := False;
      Effects   : Effect_Vectors.Vector;        --  of own changes
   end record;

   --  Ops has been checked, so nothing in here can fail and leave half a change. Every operation gives the same result
   --  in whatever order independent changes come: atoms have their place by Link, a value is only replaced by a younger
   --  one, and each person has marks of his own, whose changes come in order. The settings need no such comparison, as
   --  only the host sets them.
   procedure Apply (R : in out Replica; Change : JSON.Value; Ops : Operation_Vectors.Vector; Result : in out Outcome) is
      Who  : constant Person := Change.Int ("r");
      Last : Stamp := 0;

      --  Set or remove the mark of the author. Changed: it was the other way before.
      procedure Mark (Marks : in out Interfaces.Unsigned_64; On : Boolean; Changed : out Boolean) is
      begin
         Changed := ((Marks and Bit (Who)) /= 0) /= On;
         Marks := (if On then Marks or Bit (Who) else Marks and not Bit (Who));
      end Mark;

      --  Only own changes can be undone here.
      procedure Note (E : Effect) is
      begin
         if Who = R.Me then
            Result.Effects.Append (E);
         end if;
      end Note;

      Changed : Boolean;
   begin
      for O of Ops loop
         Last := O.Id;
         if O.Doc /= 0 and then O.Code in 'i' | 's' | 'd' | 'u' and then not Result.Docs.Contains (O.Doc) then
            Result.Docs.Append (O.Doc);
         end if;
         case O.Code is
            when 'i' =>
               declare
                  D   : constant Document_Access := Find (R, O.Doc);
                  Eff : Effect := (Kind => Inserted, Doc => O.Doc, others => <>);
                  Behind : Stamp := O.Place;
               begin
                  --  Each atom goes behind the one before it. The author's answer for yields is about the first one;
                  --  the others are alone at their place.
                  for A of O.Atoms loop
                     --  The clock goes on by 1.
                     Last := (if Eff.Ids.Is_Empty then O.Id else Last + 64);
                     Link (D.all, (Id => Last, Value => A, Written => Last, Origin => Last,
                                   Behind => Behind,
                                   Yields => (if Eff.Ids.Is_Empty then O.Yields else Starts_Line (A)), others => <>));
                     Behind := Last;
                     Eff.Ids.Append (Last);
                     R.Bytes := R.Bytes + Length (A.Text);
                  end loop;
                  R.Atoms := R.Atoms + Natural (O.Atoms.Length);
                  Note (Eff);
               end;
            when 's' =>
               declare
                  D : constant Document_Access := Find (R, O.Doc);
                  I : constant Positive := D.Index (O.Place);
                  E : Element := D.Elements (I);
                  Ids : Stamp_Vectors.Vector;
               begin
                  if E.Written < O.Id then
                     Ids.Append (O.Place);
                     Note ((Kind => Written, Doc => O.Doc, Ids => Ids, Was => E.Value, From => E.Origin, To => O.Id,
                            others => <>));
                     R.Bytes := R.Bytes - Length (E.Value.Text) + Length (O.Atoms.First_Element.Text);
                     E.Value.Kind := O.Atoms.First_Element.Kind;
                     E.Value.Text := O.Atoms.First_Element.Text;
                     E.Written := O.Id;
                     E.Origin := O.Id;
                     D.Elements.Replace_Element (I, E);
                  end if;
               end;
            when 'd' | 'u' =>
               declare
                  D   : constant Document_Access := Find (R, O.Doc);
                  Eff : Effect := (Kind => (if O.Code = 'd' then Deleted else Restored), Doc => O.Doc, others => <>);
               begin
                  for S of O.Ids loop
                     Mark (D.Elements (D.Index (S)).Marks, O.Code = 'd', Changed);
                     if Changed then
                        Eff.Ids.Append (S);
                     end if;
                  end loop;
                  Note (Eff);
               end;
            when 'D' =>
               R.Docs.Append (new Document'(Id => O.Id, Name => O.Atoms.First_Element.Text, Named => O.Id,
                                            Name_Origin => O.Id, others => <>));
               Result.Structure := True;
               Result.Docs.Append (O.Id);
               Note ((Kind => Doc_Made, Doc => O.Id, others => <>));
            when 'X' | 'Y' =>
               Mark (Find (R, O.Doc).Marks, O.Code = 'X', Changed);
               Result.Structure := True;
               if Changed then
                  Note ((Kind => (if O.Code = 'X' then Doc_Dropped else Doc_Restored), Doc => O.Doc, others => <>));
               end if;
            when 'N' =>
               declare
                  D : constant Document_Access := Find (R, O.Doc);
               begin
                  if D.Named < O.Id then
                     Note ((Kind => Doc_Named, Doc => O.Doc, Was => (Text => D.Name, others => <>),
                            From => D.Name_Origin, To => O.Id, others => <>));
                     D.Name := O.Atoms.First_Element.Text;
                     D.Named := O.Id;
                     D.Name_Origin := O.Id;
                     Result.Structure := True;
                  end if;
               end;
            when others =>                      --  P
               Note ((Kind => Set, Old => R.Settings, Now => O.Value, others => <>));
               R.Settings := O.Value;
               R.Set_At := O.Id;
               Result.Settings := True;
         end case;
      end loop;
      R.Seen (Who) := R.Seen (Who) + 1;
      R.Last_Clock (Who) := Clock_Of (Last);
      R.Clock := Integer'Max (R.Clock, Clock_Of (Last));
      Result.Applied := Result.Applied + 1;
   end Apply;

   --  Has everything arrived that this change builds upon?
   function Ready (R : Replica; Change : JSON.Value) return Boolean is
      Before : constant JSON.Value := Change.Get ("v");
   begin
      if Change.Int ("q") /= R.Seen (Change.Int ("r")) + 1 then
         return False;
      end if;
      for I in 1 .. Before.Length loop
         Need (Before.Item (I).Item (1).Int in Person, "unknown person");
         if Before.Item (I).Item (2).Int > R.Seen (Before.Item (I).Item (1).Int) then
            return False;
         end if;
      end loop;
      return True;
   end Ready;

   function List (V : Stamp_Vectors.Vector) return JSON.Value is
   begin
      return L : constant JSON.Value := JSON.New_Array do
         for S of V loop
            L.Append (JSON."+" (S));
         end loop;
      end return;
   end List;

   function Receive (R : in out Replica; Change : JSON.Value; From : Natural) return JSON.Value is
      Result : Outcome;
      Answer : constant JSON.Value := JSON.New_Object;
      Work   : Work_Count := 0;

      --  Check a change and apply it.
      procedure Take (Change : JSON.Value; Limit : Work_Count) is
         More : Work_Count;
         Ops  : constant Operation_Vectors.Vector := Checked (R, Change, More, Limit);
      begin
         Apply (R, Change, Ops, Result);
         Work := Work_Count'Min (Work + More, Work_Count (Integer'Last));
      end Take;
   begin
      Need (Change.Kind = JSON.Object_Kind and then Change.Int ("r") in Person and then Change.Int ("q") > 0,
            "this is no change");
      Need (Change.Int ("r") /= R.Me, "a change in somebody else's name");
      if From /= 0 then
         Need (Change.Int ("r") = From, "a change in somebody else's name");
         Need (R.May_Edit (From), "this person may only read");
         Need (Ready (R, Change), "a change out of order");
      end if;
      if Change.Int ("q") > R.Seen (Change.Int ("r")) then          --  else it is here already
         if Ready (R, Change) then
            --  What the host has let through is never refused, or copies would differ.
            Take (Change, (if From = 0 then Work_Count'Last else Max_Work));
         else
            Need (Natural (R.Waiting.Length) < Max_Waiting, "too many changes without their predecessors");
            R.Waiting.Append (Change);
         end if;
      end if;

      --  What waited for this one. Each that is applied may have been missing for any other, so the search starts
      --  again.
      declare
         I : Positive := 1;
      begin
         while Result.Applied > 0 and then I <= R.Waiting.Last_Index loop
            declare
               W : constant JSON.Value := R.Waiting (I);
            begin
               if W.Int ("q") <= R.Seen (W.Int ("r")) then
                  R.Waiting.Delete (I);
               elsif Ready (R, W) then
                  R.Waiting.Delete (I);
                  Take (W, Work_Count'Last);
                  I := 1;
               else
                  I := I + 1;
               end if;
            end;
         end loop;
      end;
      Answer.Set ("applied", Result.Applied);
      Answer.Set ("waiting", Natural (R.Waiting.Length));
      Answer.Set ("docs", List (Result.Docs));
      Answer.Set ("structure", Result.Structure);
      Answer.Set ("settings", Result.Settings);
      Answer.Set ("work", Integer (Work));
      return Answer;
   end Receive;

   --  Operations of this person become a change, take effect here, and go to the others. Raises Refused before anything
   --  has changed, also for what the host would refuse as too much work.
   function Commit (R : in out Replica; Ops : JSON.Value; Result : in out Outcome) return JSON.Value is
      Change : constant JSON.Value := JSON.New_Object;
      Before : constant JSON.Value := JSON.New_Array;
      Work   : Work_Count;
   begin
      for P in Person loop
         if R.Seen (P) > 0 and then P /= R.Me then
            declare
               L : constant JSON.Value := JSON.New_Array;
            begin
               L.Append (JSON."+" (P));
               L.Append (JSON."+" (R.Seen (P)));
               Before.Append (L);
            end;
         end if;
      end loop;
      Change.Set ("r", R.Me);
      Change.Set ("q", R.Seen (R.Me) + 1);
      Change.Set ("c", R.Clock + 1);
      Change.Set ("v", Before);
      Change.Set ("o", Ops);
      Apply (R, Change, Checked (R, Change, Work, Max_Work), Result);
      return Change;
   end Commit;

   ----------
   -- Edit --
   ----------

   --  What is visible, ready to be compared
   type Sequence is record
      Ids     : Stamp_Vectors.Vector;
      Atoms   : Atom_Vectors.Vector;
      Numbers : Differences.Number_Vectors.Vector;
   end record;

   --  Equal atoms get equal numbers, others never do.
   package Number_Maps is new Ada.Containers.Indefinite_Hashed_Maps (String, Positive, Ada.Strings.Hash, "=");

   --  Append an atom to S. Numbers holds the numbers given so far, under kind and text. Sequences that are compared
   --  have to share it.
   procedure Take (S : in out Sequence; Numbers : in out Number_Maps.Map; A : Atom) is
      Place : Number_Maps.Cursor;
      Is_New : Boolean;
   begin
      Numbers.Insert (A.Kind & To_String (A.Text), Natural (Numbers.Length) + 1, Place, Is_New);
      S.Atoms.Append (A);
      S.Numbers.Append (Number_Maps.Element (Place));
   end Take;

   function Visible (D : Document; Numbers : in out Number_Maps.Map) return Sequence is
      Result : Sequence;
      procedure Take_One (E : Element) is
      begin
         Result.Ids.Append (E.Id);
         Take (Result, Numbers, E.Value);
      end Take_One;
   begin
      Each_Visible (D, Take_One'Access);
      return Result;
   end Visible;

   function To_Sequence (V : JSON.Value; Numbers : in out Number_Maps.Map) return Sequence is
   begin
      return Result : Sequence do
         for I in 1 .. V.Length loop
            Take (Result, Numbers, To_Atom (V.Item (I)));
         end loop;
      end return;
   end To_Sequence;

   --  As in the specification: [kind, text, lines, indent]
   function To_JSON (A : Atom) return JSON.Value is
   begin
      return L : constant JSON.Value := JSON.New_Array do
         L.Append (JSON."+" (String'(1 => A.Kind)));
         L.Append (JSON."+" (To_String (A.Text)));
         L.Append (JSON."+" (A.Lines));
         L.Append (JSON."+" (A.Indent));
      end return;
   end To_JSON;

   --  The beginning of an operation; the caller appends the rest.
   function Op (Code : Character; Doc : Stamp) return JSON.Value is
   begin
      return O : constant JSON.Value := JSON.New_Array do
         O.Append (JSON."+" (String'(1 => Code)));
         O.Append (JSON."+" (Doc));
      end return;
   end Op;

   --  What the person has on the screen, as far as we know
   function Shown (D : Document; Numbers : in out Number_Maps.Map) return Sequence is
   begin
      return Result : Sequence do
         for A of D.Shown loop
            Result.Ids.Append (A.Id);
            Take (Result, Numbers, A.Value);
         end loop;
      end return;
   end Shown;

   procedure Set_Shown (D : in out Document; S : Sequence) is
   begin
      D.Shown.Clear;
      for I in 1 .. S.Ids.Last_Index loop
         D.Shown.Append (Shown_Atom'(S.Ids (I), S.Atoms (I)));
      end loop;
   end Set_Shown;

   --  The differences, where only New_From .. New_To - 1 may have changed. If more has, more is compared.
   --  When somebody types a second C next to a C, the numbers do not tell which of the two is new. Leaving equal atoms
   --  aside only outside the range makes it the one that was edited.
   function Between (Was, Now : Differences.Number_Vectors.Vector; New_From, New_To : Natural)
     return Differences.Hunk_Vectors.Vector is
      A : constant Natural := Natural (Was.Length);
      B : constant Natural := Natural (Now.Length);
      Head, Tail : Natural := 0;
      Old_Part, New_Part : Differences.Number_Vectors.Vector;
   begin
      while Head < Integer'Min (New_From, Integer'Min (A, B)) and then Was (Head + 1) = Now (Head + 1) loop
         Head := Head + 1;
      end loop;
      while Tail < B - Integer'Min (B, New_To) and then Tail < Integer'Min (A, B) - Head
        and then Was (A - Tail) = Now (B - Tail) loop
         Tail := Tail + 1;
      end loop;
      for I in Head + 1 .. A - Tail loop
         Old_Part.Append (Was (I));
      end loop;
      for I in Head + 1 .. B - Tail loop
         New_Part.Append (Now (I));
      end loop;
      return Result : Differences.Hunk_Vectors.Vector := Differences.Between (Old_Part, New_Part) do
         for H of Result loop
            H.Old_First := H.Old_First + Head;
            H.New_First := H.New_First + Head;
         end loop;
      end return;
   end Between;

   --  Typing in a token gives it a new text and leaves it the same atom. So two people who edit one token do not end up
   --  with two.
   Max_Rewritten : constant := 3;

   --  Append to Ops what turns Was, which are atoms of D, into Now. Each is the work of one operation. Work adds up the
   --  steps over all documents of a change, but without those of a document that is replaced as one piece.
   procedure Compare (Ops : JSON.Value; Doc : Stamp; D : Document; Was, Now : Sequence; Each : Work_Count;
                      Work : in out Work_Count; New_From : Natural := 0; New_To : Natural := Natural'Last) is

      --  Very many places would be too much work for the others: then all from the first to the last one is replaced.
      function Places return Differences.Hunk_Vectors.Vector is
         More : Work_Count := 0;
      begin
         return Result : Differences.Hunk_Vectors.Vector := Between (Was.Numbers, Now.Numbers, New_From, New_To) do
            for H of Result loop
               More := More + Each * (if H.Old_Count = 0 or else H.New_Count = 0 then 1 else Max_Rewritten)
                 + Work_Count (H.Old_Count);
               if H.New_Count > 0 then
                  More := More + Work_Count (D.Elements.Length) + Work_Count (Now.Atoms.Length);
               end if;
            end loop;
            if Natural (Result.Length) > 1 and then Work + More > Max_Own_Work then
               declare
                  A : constant Differences.Hunk := Result.First_Element;
                  B : constant Differences.Hunk := Result.Last_Element;
               begin
                  Result.Clear;
                  Result.Append (Differences.Hunk'(A.Old_First, B.Old_First + B.Old_Count - A.Old_First,
                                                   A.New_First, B.New_First + B.New_Count - A.New_First));
               end;
            else
               Work := Work + More;
            end if;
         end return;
      end Places;
   begin
      for H of Places loop
         if H.Old_Count = H.New_Count and then H.Old_Count <= Max_Rewritten
           and then (for all I in 0 .. H.Old_Count - 1 =>
                     Was.Atoms (H.Old_First + I).Kind = Now.Atoms (H.New_First + I).Kind)
         then
            for I in 0 .. H.Old_Count - 1 loop
               if Was.Atoms (H.Old_First + I).Text /= Now.Atoms (H.New_First + I).Text then
                  declare
                     O : constant JSON.Value := Op ('s', Doc);
                     A : constant Atom := Now.Atoms (H.New_First + I);
                  begin
                     O.Append (JSON."+" (Was.Ids (H.Old_First + I)));
                     O.Append (JSON."+" (String'(1 => A.Kind)));
                     O.Append (JSON."+" (To_String (A.Text)));
                     Ops.Append (O);
                  end;
               end if;
            end loop;
         else
            if H.New_Count > 0 then
               declare
                  O : constant JSON.Value := Op ('i', Doc);
                  L : constant JSON.Value := JSON.New_Array;
                  Behind : constant Stamp := (if H.Old_First = 1 then 0 else Was.Ids (H.Old_First - 1));
               begin
                  for I in 0 .. H.New_Count - 1 loop
                     L.Append (To_JSON (Now.Atoms (H.New_First + I)));
                  end loop;
                  O.Append (JSON."+" (Behind));
                  O.Append (L);
                  O.Append (JSON."+" (Boolean'Pos (Starts_Line (Now.Atoms (H.New_First))
                                                   and then All_Yield (D, Behind))));
                  Ops.Append (O);
               end;
            end if;
            if H.Old_Count > 0 then
               declare
                  O : constant JSON.Value := Op ('d', Doc);
                  L : constant JSON.Value := JSON.New_Array;
               begin
                  for I in 0 .. H.Old_Count - 1 loop
                     L.Append (JSON."+" (Was.Ids (H.Old_First + I)));
                  end loop;
                  O.Append (L);
                  Ops.Append (O);
               end;
            end if;
         end if;
      end loop;
   end Compare;

   --  Compares every document with the copy and commits all differences as one change. Until Commit only Ops is built,
   --  so an exception leaves the copy as it was.
   function Edit (R : in out Replica; Args : JSON.Value) return JSON.Value is
      Ops    : constant JSON.Value := JSON.New_Array;
      Docs   : constant JSON.Value := Args.Get ("docs");
      Gone   : constant JSON.Value := Args.Get ("gone");
      Result : Outcome;
      Work   : Work_Count := 0;
      Each   : Work_Count;
      Edited, Held : Stamp_Vectors.Vector;

      --  The stamp the next operation of this change will get: a new document is referred to before it exists.
      function Coming return Stamp is
         Clock : Natural := R.Clock + 1;
      begin
         for I in 1 .. Ops.Length loop
            Clock := Clock + (if Ops.Item (I).Item (1).Str = "i" then Ops.Item (I).Item (4).Length else 1);
         end loop;
         return To_Stamp (Clock, R.Me);
      end Coming;

      --  The person sees what the copy holds now, except where something was held back: Patch brings that.
      procedure Note_Shown is
      begin
         for Id of Edited loop
            declare
               D : constant Document_Access := Find (R, Id);
               Numbers : Number_Maps.Map;
            begin
               Set_Shown (D.all, Visible (D.all, Numbers));
            end;
         end loop;
         for Id of Held loop
            Find (R, Id).Shown.Clear;
         end loop;
      end Note_Shown;
   begin
      --  As if all of them were new
      Each := Operation_Work (Natural (R.Docs.Length) + Docs.Length);
      for I in 1 .. Docs.Length loop
         declare
            V   : constant JSON.Value := Docs.Item (I);
            Numbers : Number_Maps.Map;
            Now : constant Sequence := To_Sequence (V.Get ("atoms"), Numbers);
            Id  : Stamp := V.Int ("doc");
         begin
            if Id = 0 then
               Id := Coming;
               declare
                  O : constant JSON.Value := JSON.New_Array;
               begin
                  O.Append (JSON."+" ("D"));
                  O.Append (JSON."+" (V.Str ("name")));
                  Ops.Append (O);
               end;
               Compare (Ops, Id, (others => <>), (others => <>), Now, Each, Work);
               Edited.Append (Id);
            else
               if V.Has ("name") then           --  given only if it is to be renamed
                  declare
                     O : constant JSON.Value := Op ('N', Known (R, Id).Id);
                  begin
                     O.Append (JSON."+" (V.Str ("name")));
                     Ops.Append (O);
                  end;
               end if;
               if not V.Has ("atoms") then
                  null;
               elsif V.Bool ("held") then
                  Compare (Ops, Id, Known (R, Id).all, Shown (Known (R, Id).all, Numbers), Now, Each, Work);
                  Held.Append (Id);
               else
                  if V.Has ("near") then
                     Compare (Ops, Id, Known (R, Id).all, Visible (Known (R, Id).all, Numbers), Now, Each, Work,
                              Integer'Max (0, V.Get ("near").Item (1).Int),
                              Integer'Max (0, V.Get ("near").Item (2).Int));
                  else
                     Compare (Ops, Id, Known (R, Id).all, Visible (Known (R, Id).all, Numbers), Now, Each, Work);
                  end if;
                  Edited.Append (Id);
               end if;
            end if;
         end;
      end loop;
      for I in 1 .. Gone.Length loop
         Ops.Append (Op ('X', Known (R, Gone.Item (I).Int).Id));
      end loop;
      if Args.Has ("settings") and then not Args.Get ("settings").Same (R.Settings) then
         declare
            O : constant JSON.Value := JSON.New_Array;
         begin
            O.Append (JSON."+" ("P"));
            O.Append (Args.Get ("settings"));
            Ops.Append (O);
         end;
      end if;
      if Ops.Length = 0 then
         Note_Shown;
         return JSON.Null_Value;
      end if;
      return Change : constant JSON.Value := Commit (R, Ops, Result) do
         Note_Shown;
         if Args.Bool ("undo", True) then
            if Args.Bool ("join") and then not R.Undo_Steps.Is_Empty and then R.Redo_Steps.Is_Empty then
               for E of Result.Effects loop
                  R.Undo_Steps (R.Undo_Steps.Last_Index).Append (E);
               end loop;
            else
               R.Undo_Steps.Append (Result.Effects);
               if Natural (R.Undo_Steps.Length) > Max_Steps then
                  R.Undo_Steps.Delete_First;
               end if;
            end if;
            R.Redo_Steps.Clear;
         end if;
      end return;
   end Edit;

   ----------
   -- Undo --
   ----------

   --  For a loop over two values
   type Lists is array (Positive range <>) of JSON.Value;

   --  The settings, but without the crates that a step added, and with those that it removed. Targets, runtime, CI
   --  files and what was added since stay as they are. The plan ("lock") keeps what it has and gets back what the old
   --  one had: the page only uses the releases that the crates need. Old and Now are the settings before and after the
   --  step.
   function Other_Crates (Current, Old, Now : JSON.Value) return JSON.Value is

      function Has (List : JSON.Value; Name : String) return Boolean is
        (for some I in 1 .. List.Length => List.Item (I).Str = Name);

      function Has_Release (List : JSON.Value; Name : String) return Boolean is
        (for some I in 1 .. List.Length => List.Item (I).Str ("name") = Name);

      Was    : constant JSON.Value := Old.Get ("crates");
      Made   : constant JSON.Value := Now.Get ("crates");
      Here   : constant JSON.Value := Current.Get ("crates");
      Crates : constant JSON.Value := JSON.New_Array;
      Lock   : constant JSON.Value := JSON.New_Array;
   begin
      for I in 1 .. Was.Length loop
         if Has (Here, Was.Item (I).Str) or else not Has (Made, Was.Item (I).Str) then
            Crates.Append (Was.Item (I));
         end if;
      end loop;
      for I in 1 .. Here.Length loop
         if not Has (Was, Here.Item (I).Str) and then not Has (Made, Here.Item (I).Str) then
            Crates.Append (Here.Item (I));
         end if;
      end loop;
      for From of Lists'(Current.Get ("lock"), Old.Get ("lock")) loop
         if not From.Is_Null then
            for I in 1 .. From.Length loop
               if not Has_Release (Lock, From.Item (I).Str ("name")) then
                  Lock.Append (From.Item (I));
               end if;
            end loop;
         end if;
      end loop;
      return S : constant JSON.Value := JSON.New_Object do
         for I in 1 .. Current.Length loop
            S.Set (Current.Name (I),
                   (if Current.Name (I) = "crates" then Crates elsif Current.Name (I) = "lock" then Lock
                    else Current.Item (I)));
         end loop;
         if Old.Has ("lock") and then not S.Has ("lock") then
            S.Set ("lock", Lock);
         end if;
      end return;
   end Other_Crates;

   --  Each effect of the step is reversed by an ordinary operation, which others receive like any other edit. What
   --  these operations do is noted as effects again, and they are the step for the opposite direction. An atom that was
   --  inserted is not removed but marked as deleted, so redo only has to take the mark away.
   function Undo (R : in out Replica; Redo : Boolean) return JSON.Value is

      Mine : constant Interfaces.Unsigned_64 := Bit (R.Me);

      --  Append the operation Code, d or u, for those atoms of E where it changes something.
      procedure Reverse_Atoms (Ops : JSON.Value; E : Effect; Code : Character) is
         D : constant Document_Access := Find (R, E.Doc);
         L : constant JSON.Value := JSON.New_Array;
         O : constant JSON.Value := Op (Code, E.Doc);
      begin
         for S of E.Ids loop
            if D /= null and then D.Index.Contains (S)
              and then ((D.Elements (D.Index (S)).Marks and Mine) /= 0) = (Code = 'u') then
               L.Append (JSON."+" (S));
            end if;
         end loop;
         if L.Length > 0 then
            O.Append (L);
            Ops.Append (O);
         end if;
      end Reverse_Atoms;

      procedure Reverse_Effect (Ops : JSON.Value; E : Effect) is
         D : constant Document_Access := Find (R, E.Doc);
      begin
         case E.Kind is
            when Inserted | Restored => Reverse_Atoms (Ops, E, 'd');
            when Deleted             => Reverse_Atoms (Ops, E, 'u');
            when Written =>
               --  Whatever somebody else has written since stays, also if an undo of one's own has brought it back.
               if D /= null and then D.Index.Contains (E.Ids.First_Element)
                 and then D.Elements (D.Index (E.Ids.First_Element)).Origin = E.To then
                  declare
                     O : constant JSON.Value := Op ('s', E.Doc);
                  begin
                     O.Append (JSON."+" (E.Ids.First_Element));
                     O.Append (JSON."+" (String'(1 => E.Was.Kind)));
                     O.Append (JSON."+" (To_String (E.Was.Text)));
                     Ops.Append (O);
                  end;
               end if;
            when Doc_Made | Doc_Restored => Ops.Append (Op ('X', E.Doc));
            when Doc_Dropped             => Ops.Append (Op ('Y', E.Doc));
            when Doc_Named =>
               if D /= null and then D.Name_Origin = E.To then
                  declare
                     O : constant JSON.Value := Op ('N', E.Doc);
                  begin
                     O.Append (JSON."+" (To_String (E.Was.Text)));
                     Ops.Append (O);
                  end;
               end if;
            when Set =>
               if not E.Old.Is_Null then
                  declare
                     O : constant JSON.Value := JSON.New_Array;
                     S : constant JSON.Value := Other_Crates (R.Settings, E.Old, E.Now);
                  begin
                     if not S.Same (R.Settings) then
                        O.Append (JSON."+" ("P"));
                        O.Append (S);
                        Ops.Append (O);
                     end if;
                  end;
               end if;
         end case;
      end Reverse_Effect;

      --  Refuse a step before any of it is taken back if the whole would break a limit, here or at the host: each
      --  effect is committed by itself below, so a limit found there would leave half a step. This is an upper bound:
      --  effects that somebody else has overwritten since count too.
      procedure Check_Step (Step : Effect_Vectors.Vector) is
         Each  : constant Work_Count := Operation_Work (Natural (R.Docs.Length));
         Work  : Work_Count := 0;
         Bytes : Natural := R.Bytes;
      begin
         Need (R.Clock <= Max_Clock - Natural (Step.Length), "the session has become too long; start a new one");
         for E of Step loop
            Work := Work + Each + Work_Count (E.Ids.Length);
            Need (Work <= Max_Work, "too much work in one change");
            if E.Kind = Written then
               Bytes := Bytes + Length (E.Was.Text);
               Need (Bytes <= Max_Bytes, "the session is full");
            elsif E.Kind = Set and then not E.Old.Is_Null then
               Check_Settings (Other_Crates (R.Settings, E.Old, E.Now));
            end if;
         end loop;
      end Check_Step;

   begin
      while (if Redo then R.Redo_Steps.Length else R.Undo_Steps.Length) > 0 loop
         declare
            Step : constant Effect_Vectors.Vector :=
              (if Redo then R.Redo_Steps.Last_Element else R.Undo_Steps.Last_Element);
            Result, All_Of_It : Outcome;
            Answer, First_Place : JSON.Value;
            Change : JSON.Value;
         begin
            Check_Step (Step);
            if Redo then
               R.Redo_Steps.Delete_Last;
            else
               R.Undo_Steps.Delete_Last;
            end if;

            --  One effect after the other, since one may depend on what the one before did. Their stamps follow one
            --  another, so that all of them together are one change again.
            for E of reverse Step loop
               declare
                  Ops : constant JSON.Value := JSON.New_Array;
               begin
                  Reverse_Effect (Ops, E);
                  if Ops.Length > 0 then
                     Result := (others => <>);
                     declare
                        Next : constant JSON.Value := Commit (R, Ops, Result);
                     begin
                        if Change.Is_Null then
                           Change := Next;
                        else
                           for I in 1 .. Ops.Length loop
                              Change.Get ("o").Append (Ops.Item (I));
                           end loop;

                           --  Commit has counted a change of its own.
                           R.Seen (R.Me) := Change.Int ("q");
                        end if;
                     end;
                     for X of Result.Effects loop
                        --  A value that was brought back is again that of whoever wrote it.
                        if X.Kind = Written and then E.Kind = Written then
                           declare
                              D : constant Document_Access := Find (R, X.Doc);
                           begin
                              D.Elements (D.Index (X.Ids.First_Element)).Origin := E.From;
                              X.To := E.From;
                           end;
                        elsif X.Kind = Doc_Named and then E.Kind = Doc_Named then
                           Find (R, X.Doc).Name_Origin := E.From;
                           X.To := E.From;
                        end if;
                        All_Of_It.Effects.Append (X);
                        if First_Place.Is_Null and then not X.Ids.Is_Empty then
                           First_Place := JSON.New_Array;
                           First_Place.Append (JSON."+" (X.Doc));
                           First_Place.Append (JSON."+" (X.Ids.First_Element));
                        end if;
                     end loop;
                     for S of Result.Docs loop
                        if not All_Of_It.Docs.Contains (S) then
                           All_Of_It.Docs.Append (S);
                        end if;
                     end loop;
                     All_Of_It.Structure := All_Of_It.Structure or Result.Structure;
                     All_Of_It.Settings := All_Of_It.Settings or Result.Settings;
                  end if;
               end;
            end loop;
            if not Change.Is_Null then
               if Redo then
                  R.Undo_Steps.Append (All_Of_It.Effects);
               else
                  R.Redo_Steps.Append (All_Of_It.Effects);
               end if;
               Answer := JSON.New_Object;
               Answer.Set ("change", Change);
               Answer.Set ("docs", List (All_Of_It.Docs));
               Answer.Set ("structure", All_Of_It.Structure);
               Answer.Set ("settings", All_Of_It.Settings);
               Answer.Set ("at", First_Place);
               return Answer;
            end if;
         end;
      end loop;
      return JSON.Null_Value;
   end Undo;

   procedure Allow (R : in out Replica; Who : Person; Edit : Boolean) is
   begin
      R.May_Edit (Who) := Edit;
   end Allow;

   -------------
   -- Reading --
   -------------

   function Docs (R : Replica) return JSON.Value is
      Result : constant JSON.Value := JSON.New_Array;
      Names  : Number_Maps.Map;
      Last   : Stamp := 0;                      --  in the order of their making, which is the same everywhere

      function Oldest_After (S : Stamp) return Document_Access is
      begin
         return Best : Document_Access do
            for D of R.Docs loop
               if D.Id > S and then (Best = null or else D.Id < Best.Id) then
                  Best := D;
               end if;
            end loop;
         end return;
      end Oldest_After;

      --  Two people made or renamed to the same name at once: the younger document gets a number, and its owner
      --  decides.
      function Free_Name (Name : String) return String is
         Cut : constant Natural := Name_End (Name);
      begin
         if not Names.Contains (Name) then
            return Name;
         end if;
         for N in 2 .. Max_Docs + 1 loop
            declare
               Image : constant String := N'Image;
               Other : constant String :=
                 Name (Name'First .. Cut) & '_' & Image (2 .. Image'Last) & Name (Cut + 1 .. Name'Last);
            begin
               if not Names.Contains (Other) then
                  return Other;
               end if;
            end;
         end loop;
         raise Refused with "too many packages of one name";
      end Free_Name;
   begin
      loop
         declare
            D : constant Document_Access := Oldest_After (Last);
         begin
            exit when D = null;
            Last := D.Id;
            if D.Marks = 0 then
               declare
                  Name : constant String := Free_Name (To_String (D.Name));
                  V    : constant JSON.Value := JSON.New_Object;
               begin
                  Names.Insert (Name, 1);
                  V.Set ("doc", D.Id);
                  V.Set ("name", Name);
                  Result.Append (V);
               end;
            end if;
         end;
      end loop;
      return Result;
   end Docs;

   function Settings (R : Replica) return JSON.Value is (R.Settings);

   --  Compares by kind and text. If the person has exactly what is in Shown, the stamps of those atoms are known, and
   --  the comparison is by stamp too: then an atom that somebody else inserted is told from an equal one beside it.
   function Patch (R : Replica; Doc : Integer; Atoms : JSON.Value) return JSON.Value is
      D        : constant Document_Access := Known (R, Doc);
      Numbers  : Number_Maps.Map;
      Was      : Sequence := To_Sequence (Atoms, Numbers);
      Now      : Sequence := Visible (D.all, Numbers);
      Result   : constant JSON.Value := JSON.New_Array;
      As_Shown : constant Boolean := Was.Atoms.Last_Index = D.Shown.Last_Index
        and then (for all I in 1 .. Was.Atoms.Last_Index =>
                    Was.Atoms (I).Kind = D.Shown (I).Value.Kind and then Was.Atoms (I).Text = D.Shown (I).Value.Text);

      --  Replace the number of an atom by one for the pair of it and the stamp.
      procedure Take (Id : Stamp; Number : in out Natural) is
         Place  : Number_Maps.Cursor;
         Is_New : Boolean;
      begin
         Numbers.Insert (Number'Image & Id'Image, Natural (Numbers.Length) + 1, Place, Is_New);
         Number := Number_Maps.Element (Place);
      end Take;
   begin
      if As_Shown then                          --  the numbers stand for the atom and its text, else for the text only
         Numbers.Clear;
         for I in 1 .. Was.Numbers.Last_Index loop
            Take (D.Shown (I).Id, Was.Numbers (I));
         end loop;
         for I in 1 .. Now.Numbers.Last_Index loop
            Take (Now.Ids (I), Now.Numbers (I));
         end loop;
      end if;
      Set_Shown (D.all, Now);
      for H of Differences.Between (Was.Numbers, Now.Numbers) loop
         declare
            L, News : constant JSON.Value := JSON.New_Array;
         begin
            for I in 0 .. H.New_Count - 1 loop
               News.Append (To_JSON (Now.Atoms (H.New_First + I)));
            end loop;
            L.Append (JSON."+" (H.Old_First - 1));
            L.Append (JSON."+" (H.Old_Count));
            L.Append (News);
            Result.Append (L);
         end;
      end loop;
      return Result;
   end Patch;

   function Stamps (R : Replica; Doc : Integer; Places : JSON.Value) return JSON.Value is
      D : constant Document_Access := Known (R, Doc);
      Result : constant JSON.Value := JSON.New_Array;
   begin
      for I in 1 .. Places.Length loop
         declare
            Wanted : constant Integer := Places.Item (I).Int;
            At_Place : Integer := -1;
            Found  : Stamp := 0;
            E      : Natural := D.First;
         begin
            while E /= 0 and then At_Place < Wanted loop
               if D.Elements (E).Marks = 0 then
                  At_Place := At_Place + 1;
                  Found := D.Elements (E).Id;
               end if;
               E := D.Elements (E).Next;
            end loop;
            Result.Append (JSON."+" (Found));
         end;
      end loop;
      return Result;
   end Stamps;

   function Places (R : Replica; Doc : Integer; Stamps : JSON.Value) return JSON.Value is
      D : constant Document_Access := Known (R, Doc);
      Result : constant JSON.Value := JSON.New_Array;
   begin
      for I in 1 .. Stamps.Length loop
         declare
            S : constant Integer := Stamps.Item (I).Int;
            At_Place : Integer := -1;
            E : Natural := (if S = 0 then 0 else D.First);
         begin
            Need (S = 0 or else (S > 0 and then D.Index.Contains (S)), "no such atom");
            while E /= 0 loop
               if D.Elements (E).Marks = 0 then
                  At_Place := At_Place + 1;
               end if;
               exit when D.Elements (E).Id = S;
               E := D.Elements (E).Next;
            end loop;
            Result.Append (JSON."+" (At_Place));
         end;
      end loop;
      return Result;
   end Places;

   --  Builds every document that stays anew, in its order, without the atoms that nobody needs.
   procedure Compact (R : in out Replica) is
      Needed : Stamp_Maps.Map;

      procedure Need_All (Steps : Step_Vectors.Vector) is
      begin
         for S of Steps loop
            for E of S loop
               if E.Doc /= 0 then
                  Needed.Include (E.Doc, 1);
               end if;
               for Id of E.Ids loop
                  Needed.Include (Id, 1);
               end loop;
            end loop;
         end loop;
      end Need_All;

      Kept : Document_Vectors.Vector;
   begin
      Need_All (R.Undo_Steps);
      Need_All (R.Redo_Steps);
      for D of R.Docs loop
         --  A text that is held back is compared with this later.
         for A of D.Shown loop
            if D.Elements (D.Index (A.Id)).Marks /= 0 then
               Needed.Include (A.Id, 1);
            end if;
         end loop;
      end loop;
      R.Waiting.Clear;
      R.Atoms := 0;
      R.Bytes := 0;
      for D of R.Docs loop
         if D.Marks /= 0 and then not Needed.Contains (D.Id) then
            Free (D);
         else
            declare
               New_D : constant Document_Access :=
                 new Document'(D.Id, D.Name, D.Named, D.Name_Origin, D.Marks, Shown => D.Shown, others => <>);
               I : Natural := D.First;
            begin
               while I /= 0 loop
                  declare
                     E : Element := D.Elements (I);
                  begin
                     I := E.Next;
                     if E.Marks = 0 or else Needed.Contains (E.Id) then
                        E.Next := 0;

                        --  As if it had been written in one go: what it was inserted behind may be forgotten.
                        E.Behind := (if New_D.Elements.Is_Empty then 0 else New_D.Elements.Last_Element.Id);
                        E.Yields := Starts_Line (E.Value);
                        New_D.Elements.Append (E);
                        New_D.Index.Insert (E.Id, New_D.Elements.Last_Index);
                        if New_D.Elements.Last_Index = 1 then
                           New_D.First := 1;
                        else
                           New_D.Elements (New_D.Elements.Last_Index - 1).Next := New_D.Elements.Last_Index;
                        end if;
                        R.Atoms := R.Atoms + 1;
                        R.Bytes := R.Bytes + Length (E.Value.Text);
                     end if;
                  end;
               end loop;
               Free (D);
               Kept.Append (New_D);
            end;
         end if;
      end loop;
      R.Docs := Kept;
   end Compact;

   function Size (R : Replica) return JSON.Value is
   begin
      return V : constant JSON.Value := JSON.New_Object do
         V.Set ("atoms", R.Atoms);
         V.Set ("bytes", R.Bytes);
         V.Set ("steps", Natural (R.Undo_Steps.Length));
      end return;
   end Size;

end Merging;
