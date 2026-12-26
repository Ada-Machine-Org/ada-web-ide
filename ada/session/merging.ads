--  SPDX-License-Identifier: AGPL-3.0-or-later
with Ada.Containers.Hashed_Maps;
with Ada.Containers.Vectors;
with Ada.Strings.Unbounded;
with Interfaces;
with JSON;

package Merging is
   --  One person's copy of the shared project. Copies that have received the same changes are the same, in whatever
   --  order these came. src/session/session.js uses it, through Session:
   --
   --    text on the screen -> atoms -> Edit -> change -> the other browsers -> Receive -> Patch -> edits of their text
   --
   --  src/session/atoms.js turns text into atoms and hunks of atoms into edits of the text. Guests are connected to
   --  the host only, who passes on what he has accepted. So the host's copy decides whose changes are allowed;
   --  every copy checks that a change keeps the rules and limits.
   --
   --  A document is a sequence of atoms: tokens, blank lines, comment marks and the words of comments. It is merged as
   --  an RGA ("Replicated abstract data types", Roh et al. 2011): an atom is inserted behind another one, and among
   --  atoms inserted at the same place the younger one comes first. An atom's stamp is unique, and higher than those of
   --  all atoms its author knew. One thing is added: a new line yields to what goes on with the line above it, so
   --  nobody's new line gets into the statement that somebody else is typing. Whether an atom yields is settled once,
   --  by its author, and only if everything that he already has at this place yields too: so it comes where he put it,
   --  and the order is the same for everybody. Atoms are not removed (but see Compact), only marked as deleted, once
   --  per person: so somebody's undo brings back what that person deleted, but not what others deleted too. The text of
   --  an atom, the name of a document and the settings are single values: the youngest stands.
   --
   --  An atom is [kind, text, lines, indent]. The kind is one letter:
   --    t  token              b  blank line         w  word of a comment
   --    o  comment that starts on its own line      v  the same as a whole line, "--" included
   --    i  the same, see below                      n  the same as a whole line
   --    a  comment that starts behind code          q  the same as a whole line
   --  i and n stand before a word that ends or divides a block ("end", "else", "when" ...) and are indented deeper than
   --  it, so they belong to the statements above. b, o, i and a have no text; the words of a comment follow its o, i or
   --  a, also those on its further lines. lines (0 .. 2) and indent (0 .. 1000) are the line breaks and columns before
   --  the atom at its author's. They only suggest a layout: atoms are equal if kind and text are.
   --
   --  A stamp is clock * 64 + person. It names an atom or a document, and tells which of two values is the younger one.
   --
   --  A change is one step of one person across all documents. It is checked as a whole before any of it is applied:
   --  { r: person, q: number, c: first stamp's clock, v: [[person, number]...] changes known before, o: operations }
   --    ["i", doc, behind, [atom...], yields: 0 or 1]   ["s", doc, atom, kind, text]   insert, write another text
   --    ["d", doc, [atom...]]   ["u", doc, [atom...]]           delete, take one's own deletion back
   --    ["D", name]   ["X", doc]   ["Y", doc]   ["N", doc, name]   new, deleted, restored, renamed document
   --    ["P", settings]                                          from the host only
   --  Here doc, behind and atom are stamps, except for the atoms inserted; behind 0 is the beginning. A person's
   --  changes are numbered from 1 on. Each operation takes one stamp, but "i" one for every atom. They are not in the
   --  change: the first has clock c, and the clock of every further one is higher by 1.
   --
   --  A document's name is that of the unit in small letters, the board if it is for one only, and the part:
   --  climate.alarm#body, board@pico#spec.
   --  Settings are { name, targets, profile, crates, lock, ci }; the last two may be missing. lock is a list of
   --  releases of crates, ci is { path: text }.

   use Ada.Strings.Unbounded;

   Refused : exception;                         --  a change or a state that breaks the rules or a limit

   subtype Person is Integer range 1 .. 63;     --  never reused within a session
   Host : constant Person := 1;

   --  What one session may hold. Everything from others is checked against these.
   Max_Text     : constant := 8_000;            --  bytes of one atom, the longest being a comment line
   Max_Atoms    : constant := 400_000;          --  deleted ones included
   Max_Bytes    : constant := 24_000_000;       --  text of all atoms
   Max_Docs     : constant := 2_000;            --  deleted ones included
   Max_Waiting  : constant := 1_000;            --  changes whose predecessors have not arrived
   Max_Steps    : constant := 500;              --  that can be undone
   Max_File     : constant := 200_000;          --  bytes of a CI file

   --  Steps to check and apply one change, as Checked in the body counts them. A guest could otherwise keep the page
   --  of the host busy for minutes. Edit stays below that, whatever a person does: from Max_Own_Work on it replaces
   --  what was edited in a document as one piece, and doing so for all documents takes less than the rest.
   Max_Work     : constant := 4_000_000;
   Max_Own_Work : constant := 2_000_000;

   type Replica is limited private;
   --  A copy of the project, with what its person can undo. Empty by default. Before one is freed, Start has to give
   --  its documents back.

   type Replica_Access is access Replica;

   procedure Start (R : in out Replica; Me : Person);
   --  Make R the empty copy of this person. What it held is gone.

   procedure Open (R : in out Replica; State : JSON.Value; Me : Person);
   --  Make R this person's copy of a project that somebody else's State returned. The state is checked. If it cannot
   --  be used, this raises an exception, Refused if a rule or limit is broken, and R is empty.

   function State (R : Replica) return JSON.Value;
   --  All that a new copy needs, deleted atoms included:
   --  { clock, seen: [[person, number of changes, clock of the last one]...], settings, set: stamp of the settings,
   --    docs: [[stamp, name, stamp of the name, [person who deleted it...], atoms]...] }
   --  with atoms: [[stamp, kind, text, lines, indent, stamp of the text, behind, yields: 0 or 1,
   --                [person who deleted it...] if anybody did]...]
   --  Not in it: steps to undo, changes that wait, and permissions.

   function Fits (Args : JSON.Value) return JSON.Value;
   --  Null, or why this cannot be shared. Args: any of { atoms, name, settings }. Limits of the whole session are not
   --  looked at.

   function Edit (R : in out Replica; Args : JSON.Value) return JSON.Value;
   --  Make the copy hold these documents. Returns the change for the others, or null if nothing differs. If this raises
   --  Refused, nothing has changed. Args:
   --  { docs: [{ doc: 0 for a new one, name, atoms, near, held }], gone: [doc...], settings, undo, join }
   --    docs      only those that are new or differ; the others stay as they are
   --    name      needed for a new document, else only given to rename it
   --    atoms     all atoms of the document. Without them it only gets another name.
   --    near      [from, to]: only the atoms from .. to - 1 of these, counted from 0, were edited. This tells equal
   --              atoms side by side apart. It is a hint: other differences are found all the same.
   --    held      the text could not be shared for a while, so it lacks what others have done since. What counts is how
   --              it differs from what Patch or Edit had last; Patch then brings what is missing.
   --    gone      documents to delete
   --    settings  the host's only; may be missing
   --    undo      false: this is no step to undo. True if missing.
   --    join      undone together with the change before, unless something has been undone since

   function Receive (R : in out Replica; Change : JSON.Value; From : Natural) return JSON.Value;
   --  Apply a change of somebody else, and those that have waited for it. One that is here already is ignored, and one
   --  whose predecessors are missing waits. From is the person at the other end of a connection to the host, or 0: then
   --  the change came through the host. A change from a person has to be that person's, allowed, the next one, and
   --  within Max_Work; else it is refused, and nothing has changed. Returns:
   --    applied    number of changes applied
   --    waiting    number of changes that wait
   --    docs       [doc...] whose atoms may be others now, new documents included; use Patch
   --    structure  documents came, went or have another name; use Docs
   --    settings   they were set
   --    work       estimate of the steps it took, as for Max_Work

   function Undo (R : in out Replica; Redo : Boolean) return JSON.Value;
   --  Take back the last step of this person, or redo it. Of the settings only the crates are taken back. What others
   --  have written since stays. Steps of which nothing is left to take back are passed. If this raises Refused, because
   --  a limit would be broken, the project is as before and the step is still there. Returns null if there is no
   --  step, else { change, docs, structure, settings, at }: the change for the others; the next three as Receive has
   --  them; and [doc, atom], the stamps of a place to show, or null.

   procedure Allow (R : in out Replica; Who : Person; Edit : Boolean);
   --  May this person change the project? Not until this says so. Only the host's copy asks, in Receive.

   function Docs (R : Replica) return JSON.Value;                         --  [{ doc, name }]; no name occurs twice
   --  The documents that nobody has deleted, the oldest first. If several have the same name, the younger ones are
   --  shown as climate_2#body and so on, in every copy alike.

   function Settings (R : Replica) return JSON.Value;
   --  Null as long as nobody has set them. This is the copy's own value, not to be changed.

   function Patch (R : Replica; Doc : Integer; Atoms : JSON.Value) return JSON.Value;
   --  [[at, count, [atom...]]...]: what to replace in Atoms, from 0 on, to get the document. All places count in Atoms
   --  as given. If Atoms are what Edit or Patch had last, the same atom is recognised even next to an equal one.
   --  The copy notes that the person sees the document now, although R is an "in" parameter. Raises Refused if there is
   --  no such document, or an atom cannot be shared.

   function Stamps (R : Replica; Doc : Integer; Places : JSON.Value) return JSON.Value;
   --  The stamps of the atoms at these indexes: [index...] -> [stamp...]. Index 0 is the first visible atom. A negative
   --  index gives 0, and one behind the end the last visible atom, or 0 if there is none. A cursor is sent to others
   --  this way, since a stamp means the same atom in every copy.

   function Places (R : Replica; Doc : Integer; Stamps : JSON.Value) return JSON.Value;
   --  The reverse: [stamp...] -> [index...]. A deleted atom's place is that of the visible one before it, or -1. Stamp
   --  0 gives -1 too. Raises Refused for a stamp that is unknown in this document.

   procedure Compact (R : in out Replica);
   --  Forget changes that wait, and deleted atoms and documents, except those that a step to undo or redo needs or that
   --  the person still has on the screen (Shown). Only while nobody else is there: others might still refer to them.

   function Size (R : Replica) return JSON.Value;                         --  { atoms, bytes, steps }
   --  Atoms and bytes of text as Max_Atoms and Max_Bytes count them, and the number of steps to undo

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

   --  An atom of a document, visible or deleted
   type Element is record
      Id      : Stamp := 0;
      Value   : Atom;
      Written : Stamp := 0;                     --  when its value was written
      Origin  : Stamp := 0;                     --  when first; differs once an undo here has brought it back
      Marks   : Interfaces.Unsigned_64 := 0;    --  who deleted it
      Behind  : Stamp := 0;                     --  the atom it was inserted behind
      Yields  : Boolean := False;               --  to atoms inserted there that do not
      Next    : Natural := 0;                   --  index in Elements of the atom that follows in the document, or 0
   end record;
   package Element_Vectors is new Ada.Containers.Vectors (Positive, Element);
   function Hash (S : Stamp) return Ada.Containers.Hash_Type is (Ada.Containers.Hash_Type'Mod (S));
   package Stamp_Maps is new Ada.Containers.Hashed_Maps (Stamp, Positive, Hash, "=");

   type Shown_Atom is record                    --  what this person has on the screen, as far as we know
      Id    : Stamp := 0;
      Value : Atom;
   end record;
   package Shown_Vectors is new Ada.Containers.Vectors (Positive, Shown_Atom);

   --  Elements are in the order in which they came, so that an index stays valid; First and Next link them in the order
   --  of the document. Index finds an atom by its stamp. Shown is what Patch or Edit had last, layout aside. It is
   --  empty before that, and after a text was held back.
   type Document is record
      Id       : Stamp := 0;
      Name     : Unbounded_String;
      Named    : Stamp := 0;                    --  when it got this name
      Name_Origin : Stamp := 0;                 --  see Origin
      Marks    : Interfaces.Unsigned_64 := 0;   --  who deleted it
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

   --  A step to undo is all effects of one change, or of several joined ones, in the order in which they happened.
   package Step_Vectors is new Ada.Containers.Vectors (Positive, Effect_Vectors.Vector, Effect_Vectors."=");
   package Value_Vectors is new Ada.Containers.Vectors (Positive, JSON.Value, JSON."=");

   type Counters is array (Person) of Natural;
   type Permissions is array (Person) of Boolean;

   type Replica is limited record
      Me         : Person := Host;
      Clock      : Natural := 0;                --  the highest in this copy
      Seen       : Counters := [others => 0];   --  number of each person's changes that were applied
      Last_Clock : Counters := [others => 0];   --  of each person's last change
      May_Edit   : Permissions := [others => False];
      Docs       : Document_Vectors.Vector;
      Settings   : JSON.Value;
      Set_At     : Stamp := 0;                  --  when the settings were set
      Waiting    : Value_Vectors.Vector;
      Atoms      : Natural := 0;
      Bytes      : Natural := 0;
      Undo_Steps : Step_Vectors.Vector;
      Redo_Steps : Step_Vectors.Vector;
   end record;

end Merging;
