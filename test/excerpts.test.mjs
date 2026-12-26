// SPDX-License-Identifier: AGPL-3.0-or-later
// Single declarations, as the mouse-over shows them: cut out of their text and laid out for a width (ada/language/excerpts.ads).
import test from 'node:test'
import assert from 'node:assert/strict'
import { declare, declaration } from '../src/ada/model.js'
import { lex } from '../src/ada/syntax.js'
import { format } from '../src/ada/format.js'
import { library, project } from './helpers.mjs'

const show = (src, name, width = 60, nth = 0) => { const u = declare(src, {}), s = u.symbols.filter(x => x.name === name)[nth]; assert.ok(s, name); return declaration(s, width).text }
const spec = `package P is
   type Colour is (Red, 'g', Blue);
   type R (N : Natural := 2) is record
      A, B : aliased Integer := 2 ** 8; --  two of them
      case N is when 0 => null; when others => C : String (1 .. N); end case;
   end record with Size => 64;
   type Hidden is private;
   type Hook is access procedure (Pin : Natural; Up : in out Boolean);
   Max, Min : constant Integer := (if 2 < 3 then 4 else 5);
   Oops, Nope : exception;
   procedure Go (A, B : in out Integer; Name : access constant String := null; Mask : Unsigned_32 := 16#FF#) with Import, Convention => C;
   function "+" (L, R : Hidden) return Hidden is (L);
   generic
      type E is (<>); with function "<" (L, R : E) return Boolean is <>; with package Q is new X.Y (<>); K : in Integer := 3;
   package G is V : E; end G;
   package Inst is new G (E => Colour, "<" => "<", Q => Z, K => 4);
   package Ren renames Interfaces;
   procedure Swap_Colours is new Swap (Colour);
   task type Worker (Id : Natural) is entry Start (1 .. 3) (X : Integer); end Worker;
   protected Box is procedure Put (X : Integer); private Kept : Integer := 0; end Box;
private
   type Hidden is new Integer range 0 .. 2 ** 8 - 1;
end P;`
const body = `package body P is
   protected body Box is
      entry Get (X : out Integer) when V > 0 is begin X := V; end Get;
   end Box;
   task body W is begin null; end W;
   function Sum (A : Arr) return Integer is
   begin
      Outer : for I in A'Range loop for X of A loop null; end loop; end loop Outer;
      Inner : declare Q : Integer; begin null; end Inner;
      <<Again>>
      if (for all K in 1 .. 3 => K > 2) then null; end if;
      return Z : Integer := 3 do null; end return;
   exception when E : others => raise;
   end Sum;
   procedure Later is separate;
end P;`

test('every kind of symbol shows its declaration', () => {
  for (const [name, text, nth] of [
    ['P', 'package P'], ['Colour', "type Colour is (Red, 'g', Blue);"], ['Red', 'Red : Colour'], ["'g'", "'g' : Colour"],
    ['R', 'type R (N : Natural := 2) is record\n   A, B : aliased Integer := 2**8;  --  two of them\n   case N is\n      when 0 =>\n         null;\n      when others =>\n         C : String (1 .. N);\n   end case;\nend record with Size => 64;'],
    ['N', 'N : Natural := 2'], ['B', 'B : aliased Integer := 2**8;'], ['C', 'C : String (1 .. N);'], ['Hidden', 'type Hidden is private;'], ['Hidden', 'type Hidden is new Integer range 0 .. 2**8 - 1;', 1], ['Up', 'Up : in out Boolean'],
    ['Min', 'Min : constant Integer := (if 2 < 3 then 4 else 5);'], ['Nope', 'Nope : exception;'], ['Mask', 'Mask : Unsigned_32 := 16#FF#'], ['"+"', 'function "+" (L, R : Hidden) return Hidden is (L);'],
    ['E', 'type E is (<>);'], ['"<"', 'with function "<" (L, R : E) return Boolean is <>;'], ['Q', 'with package Q is new X.Y (<>);'], ['K', 'K : in Integer := 3;'],
    ['G', 'generic\n   type E is (<>);\n   with function "<" (L, R : E) return Boolean is <>;\n   with package Q is new X.Y (<>);\n   K : in Integer := 3;\npackage G'],
    ['Inst', 'package Inst is new G\n  (E => Colour, "<" => "<", Q => Z, K => 4);'], ['Ren', 'package Ren renames Interfaces;'], ['Swap_Colours', 'procedure Swap_Colours is new Swap (Colour);'],
    ['Worker', 'task type Worker (Id : Natural) is\n   entry Start (1 .. 3) (X : Integer);\nend Worker;'], ['Start', 'entry Start (1 .. 3) (X : Integer);'], ['Id', 'Id : Natural'],
    ['Box', 'protected Box is\n   procedure Put (X : Integer);\nend Box;'], ['Kept', 'Kept : Integer := 0;'],
  ]) assert.equal(show(spec, name, 60, nth), text)
  for (const [name, text] of [
    ['P', 'package body P'], ['Box', 'protected body Box'], ['Get', 'entry Get (X : out Integer) when V > 0'], ['W', 'task body W'], ['Sum', 'function Sum (A : Arr) return Integer'], ['Later', 'procedure Later is separate;'],
    ['Outer', "Outer : for I in A'Range loop"], ['I', "for I in A'Range"], ['X', 'X : out Integer'], ['Inner', 'Inner : declare'], ['Again', '<<Again>>'], ['K', 'for all K in 1 .. 3'], ['Z', 'Z : Integer := 3'], ['E', 'when E : others'],
  ]) assert.equal(show(body, name), text)
})

test('a long parameter list is laid out as in an editor of that width', () => {
  const go = declare(spec, {}).symbols.find(s => s.name === 'Go')
  assert.equal(declaration(go, 60).text, 'procedure Go\n  (A,\n   B : in out Integer;\n   Name : access constant String := null;\n   Mask : Unsigned_32 := 16#FF#)\n  with Import, Convention => C;')
  const alone = 'procedure Go (A, B : in out Integer; Name : access constant String := null; Mask : Unsigned_32 := 16#FF#) with Import, Convention => C;'
  for (const w of [10, 24, 30, 41, 60, 79, 200]) assert.equal(declaration(go, w).text, format(alone, w).trimEnd())
})

test('declarations of all samples and crates keep their tokens, at any width', () => {
  const texts = Object.keys(library.projects).flatMap(i => Object.values(project(library.projects[i].name).docs)).concat([spec, body]), crates = []
  JSON.stringify(library.crates, (k, v) => { if (typeof v === 'string' && /^\s*(--.*\n|\s)*(with|package|generic|private|limited|pragma)\b[^]*\bend\b/i.test(v)) crates.push(v); return v })
  assert.ok(crates.length > 20, `${crates.length} specs`); let n = 0
  for (const [i, src] of [...texts, ...crates].entries()) {
    const u = declare(src, {}), T = u.tree.toks
    for (const s of u.symbols.filter((_, k) => i < texts.length || k % 3 === 0)) for (const w of [30, 60]) {
      const { text, tokens } = declaration(s, w), L = lex(text), what = `${u.name}.${s.name}`; n++
      assert.deepEqual(L.errors, [], what); assert.equal(L.toks.length, tokens.length, what); assert.ok(tokens.includes(s.tok), what); assert.doesNotMatch(text, /[ \t]$|^\s/, what)
      L.toks.forEach((t, k) => tokens[k] < 0 ? assert.equal(t.s, ':') : assert.equal(t.v, T[tokens[k]].v, what))
    }
  }
  assert.ok(n > 1000, `${n} declarations`)
})

test('text that is not finished is shown as far as it can be read', () => {
  assert.equal(show('package P is\n   X, Y : Integer := (1 +;\n   procedure  Q (A : Integer);\nend P;', 'Q'), 'procedure Q (A : Integer);')
  for (let n = 0; n < spec.length; n += 7) for (const src of [spec.slice(0, n), spec.slice(0, n) + ' ( ' + spec.slice(n + 9)]) { const u = declare(src, {}); for (const s of u.symbols) { const { text, tokens } = declaration(s, 40); assert.ok(text.includes(s.name) || tokens.includes(s.tok), `${n} ${s.name}: ${text}`) } }
  assert.throws(() => declaration({ unit: { src: spec, symbols: [] } }, 40), /no symbol/)
})
