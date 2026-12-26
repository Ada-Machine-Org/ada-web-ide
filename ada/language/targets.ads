--  SPDX-License-Identifier: AGPL-3.0-or-later

with Growing;
with JSON;
with Model;
with Names;
use Names;
with Units;

--  The rules about targets and runtimes: which runtime a set of targets can share, and which crates follow from both.
--  The data come from the page (src/platform/targets.js), which shows most of them itself: Project_Calls hands them
--  over once, before anything else is asked here.
--
--  Runtimes are called profiles. Each is a superset of the one before, so a profile is its rank: 0 for the smallest.
--  A target is an index into All_Targets.
package Targets is

   No_Rank : constant := -1;

   --  Texts are kept as names, because they are few and never change.
   type Target is record
      Id, Title, Short : Name;
      Hal              : Name;  --  the crate that is only for this target
      Max              : Natural;  --  the highest profile it can run
      Fixed            : Integer := No_Rank;  --  a profile that it has in any case, whatever the project asks for
   end record;
   package Target_Lists is new Growing (Target);

   --  A crate of the index that only some targets can use
   type Restriction is record
      Crate, Only, Why : Name;  --  Only: the ids of the targets, each between two blanks
   end record;
   package Restriction_Lists is new Growing (Restriction);

   package Number_Lists renames Model.Number_Lists;
   package Name_Lists renames Units.Name_Lists;

   All_Targets  : Target_Lists.List;
   Profiles     : Name_Lists.List;
   Restrictions : Restriction_Lists.List;

   Tasking_Rank   : constant := 1;  --  from this profile on there are tasks, protected objects and delays
   Embedded_Rank  : constant := 2;  --  from this one on there is finalization
   Tasking_Crate  : constant String := "machine_tasking";

   --  Data has the members profiles: [id], targets: [{ id, name, short, hal, max, fixed }] and
   --  index: [{ name, only: [id], why }]. Replaces what was there.
   procedure Set (Data : JSON.Value);

   --  No_Rank if there is no such profile
   function Rank (Profile : Name) return Integer;

   --  Constraint_Error if there is no such target
   function Find (Id : Name) return Natural;

   --  The profile that target T has when the project is built for Rank
   function Effective (T : Natural; Rank : Integer) return Integer is
     (Integer'Max (All_Targets.Data (T).Fixed, Rank));

   --  The highest profile that all of these targets can run, and the first target that allows no more; By is -1 if
   --  they can run every profile.
   type Limits is record
      Max : Integer;
      By  : Integer := -1;
   end record;
   function Limit_Of (Selected : Number_Lists.List) return Limits;

   --  Appends the crates that a project gets without asking.
   procedure Add_Preset (Selected : Number_Lists.List; Rank : Integer; Crates : in out Name_Lists.List);

   --  Why crate C does not run on target T; Nameless if nothing is known against it
   function Refusal (C : Name; T : Natural) return Name;

end Targets;
