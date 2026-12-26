--  SPDX-License-Identifier: AGPL-3.0-or-later
--  The crates of an index: which versions there are, and the releases that were read so far.

with JSON;
with Texts;

package Catalogue is

   Error : exception;

   --  { crates: [{ n: name, d: description, t: [tag], l: licences, v: [version, newest first], w: why the page
   --    cannot use it, p: [name it also provides], x: index }], indexes: [{ name, raw }] }, as tools/build-catalogue.mjs writes it
   procedure Open (C : JSON.Value);

   function Has (Crate : String) return Boolean;
   function Versions_Of (Crate : String) return Texts.Lists.Vector;
   function Providers (Name : String) return Texts.Lists.Vector;                --  other crates that count as this one
   function Address (Crate, Version : String) return String;                    --  of the manifest

   procedure Add (Release : JSON.Value);                                        --  see package Releases
   function Release (Crate, Version : String) return JSON.Value;                --  null if it was not read yet
   procedure Forget;                                                            --  the releases, not the crates

   --  Best first: { found, crates: [{ name, version, description, licenses, tags, why }] }
   function Search (Text : String; Limit : Positive) return JSON.Value;

end Catalogue;
