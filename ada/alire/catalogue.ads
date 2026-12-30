--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2012;

with JSON;
with Texts;

--  The crates of the indexes: which versions there are, and the releases that were read so far.
--  This is the state of the module. Alire fills it, Solver asks it.
--  A crate is known from the start, by the list that comes with the page; a release only once its manifest was read.
--  Names of crates are in lower case, as in the index; versions are compared as text, so they have to be written as
--  in the list.
package Catalogue is

   --  Takes a new list of crates and forgets the old one and all releases. C is what tools/build-catalogue.mjs writes:
   --  { crates: [{ n: name, d: description, t: [tag], l: licences, v: [version, newest first], w: why the page
   --    cannot use it, h: host of the sources, p: [name it also provides], x: index }], indexes: [{ name, commit, raw }] }
   --  x counts from 0 and is left out for the first index; t, l, w and p are left out if there is nothing to say,
   --  h for GitHub and if there is a w. d, t, l, w and h are about the newest version. v is empty for what only the
   --  operating system provides. raw is the address of the index's files, with "/" at the end.
   procedure Open (C : JSON.Value);

   function Has (Crate : String) return Boolean;

   --  Newest first; empty if the crate is not known
   function Versions_Of (Crate : String) return Texts.Lists.Vector;

   --  Other crates that count as this one, in at least one of their versions
   function Providers (Name : String) return Texts.Lists.Vector;

   --  Address of the manifest. The crate has to be in the list; whether it has this version is not checked.
   function Address (Crate, Version : String) return String;

   --  Release is one of package Releases. It replaces one with the same name and version.
   procedure Add (Release : JSON.Value);

   --  Null if it was not read yet
   function Release (Crate, Version : String) return JSON.Value;

   --  Forgets the releases, not the crates
   procedure Forget;

   --  Crates in whose name, description or licences, or at the start of a tag, every word of Text occurs, best first:
   --  { found, crates: [{ name, version, description, licenses, why }] }
   --  found counts all of them, crates has at most Limit. version is the newest one; licenses may be null; why is "" if
   --  the page can use the crate. An empty Text finds every crate that has a version.
   function Search (Text : String; Limit : Positive) return JSON.Value;

end Catalogue;
