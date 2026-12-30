--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with Ada.Containers.Indefinite_Ordered_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded; use Ada.Strings.Unbounded;
with Catalogue;
with Long_Texts;
with Texts;                 use Texts;
with Versions;

--  Depth first, newest version first, in the order in which the dependencies are found. A dead end knows which crates
--  led into it, and the search goes back to the latest of those at once (conflict-directed backjumping).
--
--  Rules is the list of demands in the order they were found: first those of the project, then those of each crate that
--  was chosen.  Search settles them one after the other.  Choosing a crate appends its own demands, so the search is
--  done when it gets to the end of the list.  For every rule before the present one that demands a crate, Chosen
--  has something that fits, unless it is a tool.
--
--  Rules that forbid something are passed there. They are looked at when a crate is chosen, from both sides: no rule in
--  the list may forbid it, and it may not forbid what is chosen already. Both count for the crate's own name and for
--  all names it provides. What is provided from outside has only its own name and forbids nothing, because Solve does
--  not ask for its manifest.
--
--  Jumping back loses no solution: if a dead end does not name the crate that was chosen last, then the rules that led
--  to it are there with any other version of that crate too, and it is just as dead.
package body Solver is

   function "&" (Left, Right : String) return String renames Long_Texts."&";

   Max_Tries : constant := 20_000;
   Too_Hard  : exception;
   Reading   : exception;                       --  manifests are missing, so a dead end means nothing yet

   package Names renames Texts.Sets;

   --  Crate From needs On in a version of Set, or, if Forbidden, cannot be used with one
   type Constraint is record
      From, On, Set : Unbounded_String;         --  From is "" for the project itself
      Forbidden     : Boolean := False;
   end record;
   package Constraints is new Ada.Containers.Vectors (Positive, Constraint);

   type Choice is record
      Crate, Version : Unbounded_String;        --  Crate differs from the name asked for if it only provides that
      Fixed          : Boolean := False;        --  given from outside
   end record;

   --  By the name that was asked for. A crate that stands for another name is in it twice, under both.
   package Choices is new Ada.Containers.Indefinite_Ordered_Maps (String, Choice);

   function "+" (S : String) return Unbounded_String renames To_Unbounded_String;
   function "+" (S : Unbounded_String) return String renames To_String;

   function Solve (Roots, Options : JSON.Value) return JSON.Value is

      Provided : constant JSON.Value := Options.Get ("provided");
      Prefer   : constant JSON.Value := Options.Get ("prefer");
      Tools    : constant JSON.Value := Options.Get ("tools");

      Rules  : Constraints.Vector;
      Chosen : Choices.Map;
      Need   : constant JSON.Value := JSON.New_Array;
      Why    : Unbounded_String;                --  the first dead end: that of the versions tried first
      Tries  : Natural := 0;

      function Is_Tool (Name : String) return Boolean is (for some I in 1 .. Tools.Length => Tools.Item (I).Str = Name);

      --  Parts of sentences for the reason
      function Spelled (Set : String) return String is (if Versions.Is_Any (Set) then "" else " " & Trim (Set));
      function Who (From : Unbounded_String) return String is
        (if Length (From) = 0 then "this project" elsif Chosen.Contains (+From) then +From & " "
          & (+Chosen (+From).Version) else +From);

      --  Called at each dead end. Only the first reason is kept.
      procedure Explain (Reason : String) is
      begin
         if Need.Length > 0 then
            raise Reading;
         elsif Length (Why) = 0 then
            Why := +(if Starts (Reason, "this ") then "T" & Reason (Reason'First + 1 .. Reason'Last) else Reason);
         end if;
      end Explain;

      function Demand (C : Constraint) return String is
        (Who (C.From) & (if C.Forbidden then " cannot be used together with " else " needs ") & (+C.On)
          & Spelled (+C.Set));

      --  Whether Version of what counts as Name may be used, as far as the rules known now say. If not, who is
      --  against it. Rule is the first one that is not met, 0 if all are.
      --  What Crate, which stands for Name, forbids itself does not count: a crate that provides and forbids a name
      --  wants to be the only one with it.
      procedure Judge (Crate, Name, Version : String; Allowed : out Boolean; Against : in out Names.Set;
                       Rule : out Natural) is
      begin
         Allowed := True;
         Rule := 0;
         for I in 1 .. Rules.Last_Index loop
            if +Rules (I).On = Name and then not (Rules (I).Forbidden and then +Rules (I).From = Crate)
              and then Versions.Is_In (Version, +Rules (I).Set) = Rules (I).Forbidden
            then
               Allowed := False;
               Against.Include (+Rules (I).From);
               Rule := I;
               return;
            end if;
         end loop;
      end Judge;

      procedure Add_Rules (From : String; List : JSON.Value; Forbidden : Boolean) is
      begin
         for I in 1 .. List.Length loop
            Rules.Append (Constraint'(+From, +(List.Item (I).Str ("name")), +(List.Item (I).Str ("set")), Forbidden));
         end loop;
      end Add_Rules;

      --  Under which version a crate counts as Name; "" if it does not. Release may be null.
      function Version_As (Name, Crate, Version : String; Release : JSON.Value) return String is
         P : constant JSON.Value := Release.Get ("provides");
      begin
         if Crate = Name then
            return Version;
         end if;
         for I in 1 .. P.Length loop
            if P.Item (I).Str ("name") = Name then
               return P.Item (I).Str ("version");
            end if;
         end loop;
         return "";
      end Version_As;

      --  Whether a rule against Set concerns a crate that counts as Version of what the rule names, see Version_As
      function Forbids (Set, Version : String) return Boolean is (Version /= "" and then Versions.Is_In (Version, Set));

      --  Settles rule Next and those after it. False: a dead end, and Against has the crates whose versions led to it;
      --  "" stands for the project itself. Rules and Chosen are then as they were before the call.
      --
      --  First come the rules that need no choice: they only forbid, are about a tool, or about a crate that is chosen.
      --  For the next one the candidates are tried in this order: the preferred version, crates in use that provide the
      --  name, its versions from new to old, all versions of other crates that provide it.
      function Search (Next : Positive; Against : out Names.Set) return Boolean is
         N : Positive := Next;

         --  An earlier choice has to satisfy a rule that came later
         function Fits (Name : String; Rule : Positive) return Boolean is
           (Versions.Is_In (+Chosen (Name).Version, +Rules (Rule).Set));

      begin
         Against.Clear;
         while N <= Rules.Last_Index and then
           (Rules (N).Forbidden or else Is_Tool (+Rules (N).On) or else Chosen.Contains (+Rules (N).On))
         loop
            --  Whether something forbidden is in use is seen when a crate is chosen
            if not Rules (N).Forbidden and then Chosen.Contains (+Rules (N).On) and then not Is_Tool (+Rules (N).On)
              and then not Fits (+Rules (N).On, N) then
               declare
                  Name  : constant String := +Rules (N).On;
                  Here  : constant Choice := Chosen (Name);
                  Other : Natural := 0;
               begin
                  for I in 1 .. N - 1 loop
                     if +Rules (I).On = Name and then not Rules (I).Forbidden then
                        Against.Include (+Rules (I).From);
                        Other := (if Other = 0 or else not Versions.Is_Any (+Rules (I).Set) then I else Other);
                     end if;
                  end loop;
                  Against.Include (+Rules (N).From);
                  Against.Include (+Here.Crate);
                  Explain
                    (Demand (Rules (N))
                     & (if Here.Fixed then ". This environment has " & Name & " " & (+Here.Version)
                        elsif Other > 0 and then not Versions.Is_Any (+Rules (Other).Set) then
                          ", but " & Demand (Rules (Other))
                        else ", but " & Name & " " & (+Here.Version) & " is already in use"));
                  return False;
               end;
            end if;
            N := N + 1;
         end loop;
         if N > Rules.Last_Index then
            return True;
         end if;

         declare
            Name    : constant String := +Rules (N).On;
            Mark    : constant Natural := Rules.Last_Index;
            Blame   : Names.Set;                --  of all candidates together
            Any     : Boolean := False;         --  a candidate was tried
            Refused : Natural := 0;             --  the rule that ruled out the version tried first
            Result  : Boolean := False;
            Back    : Boolean := False;         --  the reason lies further up
            Missing : Unbounded_String;

            --  A crate that is in use for another reason provides Name too. It was chosen further up, so if that fails,
            --  another version of it may be the way out: it stays among those to blame.
            procedure Reuse (Crate : String) is
               Here    : constant Choice := Chosen (Crate);
               R       : constant JSON.Value := Catalogue.Release (Crate, +Here.Version);
               Counts  : constant String :=
                 (if R.Is_Null then +Here.Version else Version_As (Name, Crate, +Here.Version, R));
               Allowed : Boolean := Counts /= "";
               Rule    : Natural;
               Deeper  : Names.Set;
            begin
               if Result or else Back then
                  return;
               end if;
               if Allowed and then not R.Is_Null then
                  Judge (Crate, Name, Counts, Allowed, Blame, Rule);
               end if;
               if not Allowed then
                  Blame.Include (Crate);
                  return;
               end if;
               Tries := Tries + 1;
               if Tries > Max_Tries then
                  raise Too_Hard;
               end if;
               Any := True;
               Chosen.Include (Name, Choice'(+Crate, +Counts, False));
               if Search (N + 1, Deeper) then
                  Result := True;
                  return;
               end if;
               Chosen.Delete (Name);
               if Deeper.Contains (Crate) then
                  Blame.Union (Deeper);
               else
                  Blame := Deeper;
                  Back := True;
               end if;
            end Reuse;

            --  Chooses this version of Crate for Name, if the rules allow it, and goes on with the rest. A release
            --  whose manifest was not read goes to Need. Under its own name it is then taken as one without demands, so
            --  that one round finds more than one missing manifest.
            procedure Try (Crate, Version : String) is
               R       : JSON.Value;
               Allowed : Boolean;
               Rule    : Natural;
               Counts  : Unbounded_String := +Version;     --  the version it provides under this name
               Deeper  : Names.Set;
            begin
               if Result or else Back then
                  return;
               end if;
               if Crate = Name then
                  Judge (Crate, Name, Version, Allowed, Blame, Rule);
                  if not Allowed then
                     Refused := (if Refused = 0 then Rule else Refused);
                     return;
                  end if;
               elsif Chosen.Contains (Crate) then               --  see Reuse
                  Blame.Include (+Chosen (Crate).Crate);        --  another crate may stand for it
                  return;
               end if;
               Tries := Tries + 1;
               if Tries > Max_Tries then
                  raise Too_Hard;
               end if;
               R := Catalogue.Release (Crate, Version);

               --  Nobody may forbid it, under its own name or one it provides
               for F of Rules loop
                  if F.Forbidden and then Forbids (+F.Set, Version_As (+F.On, Crate, Version, R)) then
                     Missing := +(Who (F.From) & " cannot be used together with " & Crate);
                     Blame.Include (+F.From);
                     return;
                  end if;
               end loop;
               if R.Is_Null then
                  declare
                     M : constant JSON.Value := JSON.New_Object;
                  begin
                     M.Set ("name", Crate);
                     M.Set ("version", Version);
                     M.Set ("url", Catalogue.Address (Crate, Version));
                     Need.Append (M);
                  end;
               elsif not R.Bool ("available") then
                  Missing := +(Crate & " " & Version & " is not available for this system");
                  return;
               end if;
               if Crate /= Name then
                  Counts := +Version_As (Name, Crate, Version, R);
                  if Length (Counts) = 0 then
                     return;
                  end if;
                  Judge (Crate, Name, +Counts, Allowed, Blame, Rule);
                  if not Allowed then
                     return;
                  end if;
               end if;

               --  What it forbids must not be there yet
               for I in 1 .. R.Get ("forbids").Length loop
                  declare
                     F : constant JSON.Value := R.Get ("forbids").Item (I);
                  begin
                     for C in Chosen.Iterate loop
                        declare
                           O : constant String := Choices.Key (C);
                           V : constant String := +Chosen (C).Version;
                        begin
                           if +Chosen (C).Crate = O
                             and then Forbids (F.Str ("set"),
                               Version_As (F.Str ("name"), O, V, Catalogue.Release (O, V)))
                           then
                              Missing := +(Crate & " " & Version & " cannot be used together with " & O);
                              Blame.Include (O);
                              return;
                           end if;
                        end;
                     end loop;
                  end;
               end loop;

               Any := True;
               Chosen.Include (Name, Choice'(+Crate, Counts, False));
               if Crate /= Name then
                  Chosen.Include (Crate, Choice'(+Crate, +Version, False));
               end if;
               Add_Rules (Crate, R.Get ("depends"), Forbidden => False);
               Add_Rules (Crate, R.Get ("forbids"), Forbidden => True);
               if Search (N + 1, Deeper) then
                  Result := True;
                  return;
               end if;
               Rules.Delete_Last (Ada.Containers.Count_Type (Rules.Last_Index - Mark));
               Chosen.Delete (Name);
               if Crate /= Name then
                  Chosen.Delete (Crate);
               end if;
               if not Deeper.Contains (Crate) then              --  another version would fail in the same way
                  Blame := Deeper;
                  Back := True;
               else
                  Deeper.Delete (Crate);
                  Blame.Union (Deeper);
               end if;
            end Try;

            Preferred : constant String := Prefer.Str (Name);
         begin
            --  Whoever has a rule about this name limits the candidates, so all of them belong to a dead end here.
            for I in 1 .. Rules.Last_Index loop
               if +Rules (I).On = Name then
                  Blame.Include (+Rules (I).From);
               end if;
            end loop;
            if Provided.Has (Name) then
               for I in 1 .. Rules.Last_Index loop
                  if Rules (I).Forbidden and then +Rules (I).On = Name
                    and then Forbids (+Rules (I).Set, Provided.Str (Name))
                  then
                     Against := Blame;
                     Explain (Demand (Rules (I)) & ". This environment has " & Name & " " & Provided.Str (Name));
                     return False;
                  end if;
               end loop;
               Chosen.Include (Name, Choice'(+Name, +(Provided.Str (Name)), True));
               return R : constant Boolean := Search (N, Against) do
                  if not R then
                     Chosen.Delete (Name);
                     if Against.Contains (Name) then
                        Against.Delete (Name);
                        Against.Union (Blame);           --  another version of these may not need it
                     end if;
                  end if;
               end return;
            end if;
            declare
               L : constant Lists.Vector := Catalogue.Versions_Of (Name);
            begin
               if Preferred /= "" and then L.Contains (Preferred) then
                  Try (Name, Preferred);
               end if;
               for P of Catalogue.Providers (Name) loop
                  if Chosen.Contains (P) and then not Chosen (P).Fixed and then +Chosen (P).Crate = P then
                     Reuse (P);
                  end if;
               end loop;
               for V of L loop
                  if V /= Preferred then
                     Try (Name, V);
                  end if;
               end loop;
               for P of Catalogue.Providers (Name) loop
                  for V of Catalogue.Versions_Of (P) loop
                     Try (P, V);
                  end loop;
               end loop;
               if Result then
                  return True;
               elsif not Any then
                  Explain
                    (Demand (Rules (N))
                     & (if Length (Missing) > 0 then ". " & (+Missing)
                        elsif L.Is_Empty and then not Catalogue.Providers (Name).Is_Empty then
                          ", but no crate that provides it fits"
                        elsif not Catalogue.Has (Name) then ", which is not in the index"
                        elsif L.Is_Empty then ", which is a library or program of a computer's operating system"
                        elsif Refused > 0 and then Refused /= N then ", but " & Demand (Rules (Refused))
                        else ". The index has " & (if L.Last_Index = 1 then "only " else "") & L.First_Element
                          & (if L.Last_Index > 1 then " and older" else "")));
               end if;
            end;
            Against := Blame;
            return False;
         end;
      end Search;

      Answer  : constant JSON.Value := JSON.New_Object;
      Against : Names.Set;

      --  Dependencies before what needs them. Done is marked before the visit goes deeper, so a circle ends.
      function Sorted return JSON.Value is
         List : constant JSON.Value := JSON.New_Array;
         Done : Names.Set;
         procedure Visit (Name : String) is
         begin
            if Done.Contains (Name) or else not Chosen.Contains (Name) or else Chosen (Name).Fixed then
               return;
            elsif +Chosen (Name).Crate /= Name then
               Visit (+Chosen (Name).Crate);
               return;
            end if;
            Done.Insert (Name);
            declare
               R : constant JSON.Value := Catalogue.Release (Name, +Chosen (Name).Version);
            begin
               for I in 1 .. R.Get ("depends").Length loop
                  Visit (R.Get ("depends").Item (I).Str ("name"));
               end loop;
               List.Append (R);
            end;
         end Visit;
      begin
         for C in Chosen.Iterate loop
            Visit (Choices.Key (C));
         end loop;
         return List;
      end Sorted;

   begin
      Add_Rules ("", Roots, Forbidden => False);

      --  A solution or a dead end counts only if no manifest is missing.
      begin
         if Search (1, Against) then
            if Need.Length = 0 then
               Answer.Set ("crates", Sorted);
               return Answer;
            end if;
         elsif Need.Length = 0 then
            Answer.Set ("why", (+Why) & ".");
            return Answer;
         end if;
      exception
         when Reading  => null;
         when Too_Hard =>
            Answer.Set ("why", "No versions that fit together were found in reasonable time. One of the conflicts: "
              & (+Why) & ".");
            return Answer;
      end;
      Answer.Set ("need", Need);
      return Answer;
   end Solve;

end Solver;
