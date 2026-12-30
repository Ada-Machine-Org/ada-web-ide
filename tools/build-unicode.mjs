// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes ada/language/unicode_tables.ads: what String.toLowerCase knows, so that Ada and JavaScript agree on names beyond ASCII.
// Usage: node tools/build-unicode.mjs > ada/language/unicode_tables.ads
const ranges = f => { const r = []; for (let c = 0x80; c < 0x110000; c++) { if (c >= 0xd800 && c < 0xe000) continue; const on = f(String.fromCodePoint(c)), l = r.at(-1); if (on) l && l[1] === c - 1 ? l[1] = c : r.push([c, c]) } return r }
const lower = []
for (let c = 0x80; c < 0x110000; c++) {
  if (c >= 0xd800 && c < 0xe000) continue
  const s = String.fromCodePoint(c).toLowerCase(), d = s.codePointAt(0) - c; if (!d || s.length > String.fromCodePoint(s.codePointAt(0)).length) continue      // U+0130 becomes two characters
  const l = lower.at(-1), step = l && c - l[1]
  if (l && l[3] === d && (step === 1 || step === 2) && (l[2] === step || l[0] === l[1])) { l[1] = c; l[2] = step } else lower.push([c, c, 1, d])
}
const list = (l, per) => { const t = l.map(x => `(${x.join(', ')})`), o = []; for (let i = 0; i < t.length; i += per) o.push('      ' + t.slice(i, i + per).join(', ')); return o.join(',\n') }
const table = (name, l) => `   ${name} : constant Range_List :=\n     [\n${list(l, 6)}];\n`
console.log(`--  SPDX-License-Identifier: AGPL-3.0-or-later
pragma Ada_2022;

--  Written by tools/build-unicode.mjs from Unicode ${process.versions.unicode}. Not edited by hand.
package Unicode_Tables with SPARK_Mode is

   --  Lower: characters from U+0080 on whose lower case is one other character. Cased and Case_Ignorable: the Unicode
   --  properties of these names, which decide how a capital sigma is written in lower case.
   --  All three are in ascending order without overlaps, which the binary search in Unicode_Text needs.

   pragma Style_Checks (Off);
   pragma Suppress (All_Checks);  --  only proved bodies use it

   type Range_Of is record
      First, Last : Natural;
   end record;
   subtype Table_Index is Positive range 1 .. 1_000;
   type Range_List is array (Table_Index range <>) of Range_Of;

   --  First, First + Step .. Last become To, To + Step and so on
   type Mapping is record
      First, Last, To : Natural range 0 .. 16#1_FFFF#;
      Step            : Positive range 1 .. 2;
   end record;
   type Mapping_List is array (Table_Index range <>) of Mapping;

   Lower : constant Mapping_List :=
     [
${list(lower.map(([first, last, step, d]) => [first, last, first + d, step]), 5)}];

${table('Cased', ranges(c => /\p{Cased}/u.test(c)))}
${table('Case_Ignorable', ranges(c => /\p{Case_Ignorable}/u.test(c)))}
end Unicode_Tables;`)
