--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Strings.Fixed;

package body Targets is

   procedure Set (Data : JSON.Value) is
      function Rank_In (V : JSON.Value; Member : String) return Integer is
        (if V.Get (Member).Is_Null then No_Rank else Rank (Name_Of (V.Str (Member))));
      List : JSON.Value := Data.Get ("profiles");
   begin
      Name_Lists.Clear (Profiles);
      Target_Lists.Clear (All_Targets);
      Restriction_Lists.Clear (Restrictions);
      for I in 1 .. List.Length loop
         Name_Lists.Append (Profiles, Name_Of (List.Item (I).Str));
      end loop;
      List := Data.Get ("targets");
      for I in 1 .. List.Length loop
         declare
            T : constant JSON.Value := List.Item (I);
         begin
            Target_Lists.Append
              (All_Targets,
               (Id    => Name_Of (T.Str ("id")),
                Title => Name_Of (T.Str ("name")),
                Short => Name_Of (T.Str ("short")),
                Hal   => Name_Of (T.Str ("hal")),
                Max   => Rank_In (T, "max"),
                Fixed => Rank_In (T, "fixed")));
         end;
      end loop;
      List := Data.Get ("index");
      for I in 1 .. List.Length loop
         declare
            Only : constant JSON.Value := List.Item (I).Get ("only");
            Ids  : Name := Name_Of (" ");
         begin
            for K in 1 .. Only.Length loop
               Ids := Name_Of (Image (Ids) & Only.Item (K).Str & " ");
            end loop;
            Restriction_Lists.Append
              (Restrictions, (Name_Of (List.Item (I).Str ("name")), Ids, Name_Of (List.Item (I).Str ("why"))));
         end;
      end loop;
   end Set;

   function Rank (Profile : Name) return Integer is
   begin
      for I in 0 .. Profiles.Count - 1 loop
         if Profiles.Data (I) = Profile then
            return I;
         end if;
      end loop;
      return No_Rank;
   end Rank;

   function Find (Id : Name) return Natural is
   begin
      for I in 0 .. All_Targets.Count - 1 loop
         if All_Targets.Data (I).Id = Id then
            return I;
         end if;
      end loop;
      raise Constraint_Error with "no target " & Image (Id);
   end Find;

   function Limit_Of (Selected : Number_Lists.List) return Limits is
      R : Limits := (Profiles.Count - 1, -1);
   begin
      for I in 0 .. Selected.Count - 1 loop
         if All_Targets.Data (Selected.Data (I)).Max < R.Max then
            R := (All_Targets.Data (Selected.Data (I)).Max, Selected.Data (I));
         end if;
      end loop;
      return R;
   end Limit_Of;

   procedure Add_Preset (Selected : Number_Lists.List; Rank : Integer; Crates : in out Name_Lists.List) is
   begin
      Name_Lists.Append (Crates, Name_Of ("machine"));
      Name_Lists.Append (Crates, Name_Of ("machine_blocking"));
      Name_Lists.Append (Crates, Name_Of ("machine_async"));
      Name_Lists.Append (Crates, Name_Of ("machine_regmap"));
      if (for some I in 0 .. Selected.Count - 1 => Effective (Selected.Data (I), Rank) >= Tasking_Rank) then
         Name_Lists.Append (Crates, Name_Of (Tasking_Crate));
      end if;
      for I in 0 .. Selected.Count - 1 loop
         Name_Lists.Append (Crates, All_Targets.Data (Selected.Data (I)).Hal);
      end loop;
   end Add_Preset;

   function Refusal (C : Name; T : Natural) return Name is
   begin
      for I in 0 .. Restrictions.Count - 1 loop
         if Restrictions.Data (I).Crate = C
              and then Ada.Strings.Fixed.Index
                         (Image (Restrictions.Data (I).Only), " " & Image (All_Targets.Data (T).Id) & " ")
                       = 0
         then
            return Restrictions.Data (I).Why;
         end if;
      end loop;
      return Nameless;
   end Refusal;

end Targets;
