--  SPDX-License-Identifier: AGPL-3.0-or-later
--  One person's copy of the shared project. Copies that have received the same changes are the same, in whatever order
--  these came.
--
--  A document is a sequence of atoms: tokens, blank lines, comment marks and the words of comments. It is merged as an
--  RGA ("Replicated abstract data types", Roh et al. 2011): an atom is inserted behind another one, and among atoms
--  inserted at the same place the younger one comes first. An atom's stamp is unique, and higher than those of all
--  atoms its author knew. One thing is added: a new line yields to what goes on with the line above it, so nobody's new
--  line gets into the statement that somebody else is typing. Whether an atom yields is settled once, by its author,
--  and only if everything that he already has at this place yields too: so it comes where he put it, and the order is
--  the same for everybody. Atoms are never removed, only marked as deleted, once per person: so somebody's undo brings
--  back what that person deleted, but not what others deleted too. The text of an atom, the name of a document and the
--  settings are single values: the youngest stands.
--
--  A change is one step of one person across all documents. It is checked as a whole before any of it is applied:
--  { r: person, q: number, c: first stamp's clock, v: [[person, number]...] changes known before, o: operations }
--    ["i", doc, behind, [[kind, text, lines, indent]...], yields: 0 or 1]   ["s", doc, atom, kind, text]
--    ["d", doc, [atom...]]   ["u", doc, [atom...]]           delete, take one's own deletion back
--    ["D", name]   ["X", doc]   ["Y", doc]   ["N", doc, name]   new, deleted, restored, renamed document
--    ["P", settings]                                          from the host only
--  Settings are { name, targets, profile, crates, lock, ci }; the last two may be missing. ci is { path: text }.

with Ada.Containers.Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Interfaces;
with JSON;

package Merging is

   use Ada.Strings.Unbounded;

   Refused : exception;                         --  a change or a state that breaks the rules or a limit

   subtype Person is Integer range 1 .. 63;     --  never reused within a session
   Host : constant Person := 1;

   --  What one session may hold. Everything from others is checked against these.
   Max_Text     : constant := 8_000;            --  bytes of one atom, the longest being a comment line
   Max_Atoms    : constant := 400_000;          --  deleted ones included
   Max_Bytes    : constant := 24_000_000;       --  text of all atoms
   Max_Docs     : constant := 2_000;
   Max_Waiting  : constant := 1_000;            --  changes whose predecessors have not arrived
   Max_Steps    : constant := 500;              --  that can be undone
   Max_File     : constant := 200_000;          --  bytes of a CI file

   --  Steps to check and apply one change. A guest could otherwise keep the page of the host busy for minutes. Edit
   --  stays below that, whatever a person does: from Max_Own_Work on it replaces what was edited in a document as one
   --  piece, and doing so for all documents takes less than the rest.
   Max_Work     : constant := 4_000_000;
   Max_Own_Work : constant := 2_000_000;

   type Replica is limited private;
   type Replica_Access is access Replica;

   procedure Start (R : in out Replica; Me : Person);
   procedure Open (R : in out Replica; State : JSON.Value; Me : Person);
   function State (R : Replica) return JSON.Value;

   --  Null, or why this cannot be shared. Args: any of { atoms, name, settings }.
   function Fits (Args : JSON.Value) return JSON.Value;

   --  Make the copy hold these documents. Args: { docs: [{ doc: 0 for a new one, name, atoms, near, held }],
   --  gone: [doc...], settings, undo, join }. If this raises Refused, nothing has changed. Without atoms a document only
   --  gets another name. held: the text could not be shared for a while, so it lacks what others have done since. What
   --  counts is how it differs from what Patch or Edit had last; Patch then brings what is missing. near: [from, to]; only atoms in this range, counted from 0, were edited. This tells equal
   --  atoms side by side apart. join: undone together with the change before. Returns the change for the others, or
   --  null.
   function Edit (R : in out Replica; Args : JSON.Value) return JSON.Value;

   --  Returns { applied, waiting, docs: [doc...] with other atoms, structure, settings, work: steps it took at most }.
   --  From is the person at the other end of a connection to the host, or 0: then the change came through the host.
   --  A change from a person has to be that person's, allowed, and the next one.
   function Receive (R : in out Replica; Change : JSON.Value; From : Natural) return JSON.Value;

   --  Take back the last step of this person, or redo it. Of the settings only the crates are taken back. Returns
   --  { change, docs, at: [doc, atom] }, or null. If this raises Refused, nothing has changed.
   function Undo (R : in out Replica; Redo : Boolean) return JSON.Value;

   procedure Allow (R : in out Replica; Who : Person; Edit : Boolean);

   function Docs (R : Replica) return JSON.Value;                         --  [{ doc, name }]; no name occurs twice
   function Settings (R : Replica) return JSON.Value;
   --  [[at, count, [atom...]]...]: what to replace in Atoms, from 0 on, to get the document.
   --  If Atoms are what Edit or Patch had last, the same atom is recognised even next to an equal one.
   function Patch (R : Replica; Doc : Integer; Atoms : JSON.Value) return JSON.Value;
   --  Places by index and by stamp: Stamps (doc, [index...]), Places (doc, [stamp...]); index 0 is the first visible
   --  atom, and a deleted atom's place is that of the visible one before it, or -1.
   function Stamps (R : Replica; Doc : Integer; Places : JSON.Value) return JSON.Value;
   function Places (R : Replica; Doc : Integer; Stamps : JSON.Value) return JSON.Value;

   --  Forget deleted atoms that no step to undo needs. Only while nobody else is there: others might still refer to
   --  them.
   procedure Compact (R : in out Replica);
   function Size (R : Replica) return JSON.Value;                         --  { atoms, bytes, steps }

private

   subtype Stamp is Natural;                    --  clock * 64 + person, so that stamps are ordered by age; 0 is none
   type Work_Count is range 0 .. 2 ** 62;
   Max_Clock : constant := Stamp'Last / 64 - 1;

   type Atom is record
      Kind   : Character := 't';
      Text   : Unbounded_String;
      Lines  : Natural := 0;                    --  how it was laid out by its author: line breaks and columns before it
      Indent : Natural := 0;
   end record;
   package Atom_Vectors is new Ada.Containers.Vectors (Positive, Atom);

   type Element is record
      Id      : Stamp := 0;
      Value   : Atom;
      Written : Stamp := 0;                     --  when its value was written
      Origin  : Stamp := 0;                     --  when first; differs once an undo here has brought it back
      Marks   : Interfaces.Unsigned_64 := 0;    --  who deleted it
      Behind  : Stamp := 0;                     --  the atom it was inserted behind
      Yields  : Boolean := False;               --  to atoms inserted there that do not
      Next    : Natural := 0;
   end record;
   package Element_Vectors is new Ada.Containers.Vectors (Positive, Element);
   function Hash (S : Stamp) return Ada.Containers.Hash_Type is (Ada.Containers.Hash_Type'Mod (S));
   package Stamp_Maps is new Ada.Containers.Hashed_Maps (Stamp, Positive, Hash, "=");

   type Shown_Atom is record                    --  what this person has on the screen, as far as we know
      Id    : Stamp := 0;
      Value : Atom;
   end record;
   package Shown_Vectors is new Ada.Containers.Vectors (Positive, Shown_Atom);

   type Document is record
      Id       : Stamp := 0;
      Name     : Unbounded_String;
      Named    : Stamp := 0;
      Name_Origin : Stamp := 0;                 --  see Origin
      Marks    : Interfaces.Unsigned_64 := 0;
      Elements : Element_Vectors.Vector;
      First    : Natural := 0;
      Index    : Stamp_Maps.Map;
      Shown    : Shown_Vectors.Vector;
   end record;
   type Document_Access is access Document;
   package Document_Vectors is new Ada.Containers.Vectors (Positive, Document_Access);
   package Stamp_Vectors is new Ada.Containers.Vectors (Positive, Stamp);

   --  What an own operation did, for its way back
   type Effects is (Inserted, Deleted, Restored, Written, Doc_Made, Doc_Dropped, Doc_Restored, Doc_Named, Set);
   type Effect is record
      Kind : Effects;
      Doc  : Stamp := 0;
      Ids  : Stamp_Vectors.Vector;
      Was  : Atom;                              --  Doc_Named: Text is the old name
      From : Stamp := 0;                        --  Written, Doc_Named: the origin of the old value and of the new one
      To   : Stamp := 0;
      Old  : JSON.Value;                        --  Set: before and after
      Now  : JSON.Value;
   end record;
   package Effect_Vectors is new Ada.Containers.Vectors (Positive, Effect);
   package Step_Vectors is new Ada.Containers.Vectors (Positive, Effect_Vectors.Vector, Effect_Vectors."=");
   package Value_Vectors is new Ada.Containers.Vectors (Positive, JSON.Value, JSON."=");

   type Counters is array (Person) of Natural;
   type Permissions is array (Person) of Boolean;

   type Replica is limited record
      Me         : Person := Host;
      Clock      : Natural := 0;
      Seen       : Counters := [others => 0];
      Last_Clock : Counters := [others => 0];   --  of each person's last change
      May_Edit   : Permissions := [others => False];
      Docs       : Document_Vectors.Vector;
      Settings   : JSON.Value;
      Set_At     : Stamp := 0;
      Waiting    : Value_Vectors.Vector;
      Atoms      : Natural := 0;
      Bytes      : Natural := 0;
      Undo_Steps : Step_Vectors.Vector;
      Redo_Steps : Step_Vectors.Vector;
   end record;

end Merging;
