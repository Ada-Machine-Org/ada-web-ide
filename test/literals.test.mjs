// SPDX-License-Identifier: AGPL-3.0-or-later
// Literals that several types have: the expected type decides which one is meant.
import test from 'node:test'
import assert from 'node:assert/strict'
import { declare, World } from '../src/ada/model.js'
import { project, problems, library } from './helpers.mjs'
import * as R from '../src/ada/refactor.js'

/** Ok'a stands for an Ok that means the literal of type A, Ok'b for one of B, Ok'f for the function, Ok'u for one that is not clear. All others are not looked at. */
function check(...texts) {
  const read = texts.map(t => { const marks = []; let cut = 0; return { text: t.replace(/\b(Ok|Bad)'([abfu])\b/g, (m, n, w, at) => { marks.push([at - cut, w]); cut += 2; return n }), marks } })
  const us = read.map(({ text }, i) => declare(text, { doc: `unit ${i}`, part: /package body/.test(text) ? 'body' : 'spec', origin: 'project' })), w = new World(us, null), wrong = []
  us.forEach((u, i) => {
    const { text, marks } = read[i]; assert.deepEqual(u.tree.errors, [])
    const { refs, problems } = w.resolve(u); assert.deepEqual(problems.map(p => p.msg), [])
    for (const [at, want] of marks) {
      const k = u.tree.toks.findIndex(t => t.from === at), s = refs.get(k), t = s && w.canonical(s), before = t && t.unit.tree.toks.slice(0, t.tok).findLast(x => x.v === 'type')
      const got = w.unsure.has(u.tree.toks[k]) ? 'u' : !t ? '-' : t.kind === 'literal' ? t.unit.tree.toks[t.unit.tree.toks.indexOf(before) + 1].v : 'f'
      if (got !== want) wrong.push(`${got}, not ${want}: ${text.slice(0, at)}<<${text.slice(at)}`.replace(/\s+/g, ' ').replace(/^(.*?: ).*(.{60}<<.{30}).*$/, '$1$2'))
    }
  })
  assert.deepEqual(wrong, [])
}
const TYPES = 'type A is (Ok, Bad); type B is (Bad, Ok, Worse);'
const main = (declarations, statements = 'null;') => `procedure Main is ${TYPES} X : A; Y : B; ${declarations} begin ${statements} end Main;`

test('assignments, comparisons, membership and choices', () => check(main("X2 : constant A := Ok'a; Y2, Y3 : B := Ok'b; subtype S is B range Bad'b .. Ok'b; type D is new B; Z : D := Ok'b; Sub : S := Ok'b;", `
  X := Ok'a; Y := Ok'b; Z := Ok'b; X := (Ok'a); Y := (Ok'b);
  if Y = Ok'b or else Ok'a = X or else (X /= Ok'a and then Y < Ok'b) then null; end if;
  if Y in Ok'b | Bad'b or else X not in Bad'a .. Ok'a or else Y in Bad'b .. Ok'b then null; end if;
  case Y is when Ok'b | Bad'b => X := Ok'a; when others => case X is when Bad'a .. Ok'a => Y := Ok'b; end case; Y := Bad'b; end case;
  case X is when Bad'a => null; when Ok'a => begin null; exception when others => Y := Ok'b; end; end case;
  for I in B range Bad'b .. Ok'b loop null; end loop;
  for I in Bad'u .. Ok'u loop null; end loop;
  for I in Ok'b .. Worse loop exit when I = Ok'b; end loop;
  while Y = Ok'b loop Y := Bad'b; end loop;`)))
test('results, parameters, qualified expressions and attributes', () => check(main(`
  function F return B is (Ok'b); function G (V : A; W : B := Ok'b) return A is begin if V = Ok'a then return Ok'a; end if; return (if W = Ok'b then Ok'a else Bad'a); end G;
  procedure P (V : B) is null; procedure Q (V : A) is null; procedure Q (V : Integer) is null;
  function H (V : A) return Integer is (case V is when Ok'a => 1, when Bad'a => 2); function K return A is (case Y is when Ok'b => Ok'a, when others => Bad'a);`, `
  P (Ok'b); P (V => Ok'b); X := G (Ok'a, Ok'b); X := G (W => Ok'b, V => Ok'a); P (if X = Ok'a then Ok'b else Bad'b); Q (Ok'a);
  Y := B'(Ok'b); if A'Pos (Ok'a) = 0 or else B'Succ (Bad'b) = Ok'b or else F = Ok'b or else Ok'a = G (Ok'a) or else B'Last = Ok'b or else B'Val (1) = Ok'b then null; end if;`)))
test('aggregates, components and arrays', () => check(main(`
  type R is record One : A := Ok'a; Two : B := Ok'b; end record; type Table is array (A) of B; type Row is array (Positive range <>) of A; type Ptr is access R; type Grid is array (1 .. 2, 1 .. 2) of A;
  V : R := (Ok'a, Ok'b); V2 : R := (One => Ok'a, Two => Ok'b); T : Table := (Ok'a => Ok'b, Bad'a => Bad'b); L : Row := (Ok'a, Bad'a); L2 : Row := (1 | 2 => Ok'a, others => Bad'a);
  C : constant array (B) of A := (Ok'b => Ok'a, others => Bad'a); N : constant array (B) of Integer := (Bad'b | Ok'b => 1, Worse => 2); Rs : array (1 .. 3) of R := (1 .. 3 => (Ok'a, Ok'b)); Z : Ptr := new R'(Ok'a, Ok'b);
  Gr : Grid := (1 .. 2 => (Ok'u, Ok'u)); for A use (Ok'a => 1, Bad'a => 2);`, `
  V.One := Ok'a; Rs (1).Two := Ok'b; Z.Two := Ok'b; Z.all.One := Ok'a; T (Ok'a) := Ok'b; X := C (Ok'b); if Rs (2).One = Ok'a or else T (Bad'a) = Ok'b or else L (1) = Ok'a then null; end if;
  V := (Two => Ok'b, One => Ok'a); V := (V with delta Two => Ok'b); L (1 .. 2) := (Ok'a, Bad'a); L := (1 => Ok'a, 2 => Bad'a); Rs := (others => (One => Ok'a, Two => Ok'b));`)))
test('used packages, selected names, functions and inner scopes', () => {
  check('package P is type A is (Ok, Bad); type B is (Ok, Worse); end P;', 'with P; use P; procedure Main is type Mine is (Mine_1); X : P.A := Ok\'a; Y : P.B := P.Ok\'b; begin X := P.Ok\'a; Y := Ok\'b; if P.Ok\'b = Y then null; end if; end Main;')
  check('package P is type A is (Ok, Bad); end P;', 'package Q is type B is (Ok, Worse); end Q;', "with P, Q; use P, Q; procedure Main is X : P.A := Ok'a; Y : B := Ok'b; begin X := P.Ok'a; Y := Q.Ok'b; end Main;")
  check("procedure Main is type A is (Ok, Bad); X : A := Ok'a; procedure In_It is type B is (Ok, Worse); Y : B := Ok'b; begin X := Ok'a; Y := Ok'b; end In_It; begin X := Ok'a; end Main;")
  check("procedure Main is type A is (Ok, Bad); type C is (One, Two); function Ok return C is (One); X : A := Ok'a; Z : C := Ok'f; begin X := Ok'a; Z := Ok'f; end Main;")
  check('package P is type A is (Ok, Bad); end P;', "with P; procedure Main is type C is new P.A; type B is (Ok, Worse); X : C := Ok'a; Y : B := Ok'b; begin if X = Ok'a and then Y = Ok'b then null; end if; end Main;")
  check('package P is type A is private; First : constant A; procedure Set (V : A); private type A is (Ok, Bad); type B is (Ok, Worse); First : constant A := Ok\'a; Y : B := Ok\'b; end P;')
})
test('what is not clear stays so', () => check(main("procedure P (V : A) is null; procedure P (V : B) is null; generic V : A; package G is end G; package I is new G (V => Ok'a); package J is new G (Ok'u);", `
  P (Ok'u); X := A (Ok'u); if Ok'u = Bad'u then null; end if; Unknown_Loop : for I in Ok'u .. Bad'u loop null; end loop Unknown_Loop;`)))

test('overloads in other scopes count too', () => {
  check(main("procedure Put (V : A) is null; procedure Inner is procedure Put (V : B; W : Integer) is null; begin Put (Ok'a); Put (Ok'b, 1); Put (V => Ok'a); Put (V => Ok'b, W => 1); end Inner;"))
  check("package P is type A is (Ok, Bad); type B is (Bad, Ok); procedure Put (V : A) is null; end P;", "with P; use P; package Q is procedure Put (V : B; W : Integer) is null; end Q;", "with P, Q; use P, Q; procedure Main is begin Put (Ok'a); Put (Ok'b, 1); end Main;")
  check(main("function F (V : A) return Integer is (1); procedure Inner is function F (V : B) return Boolean is (True); I : Integer; begin I := F (Ok'u); end Inner;"))
})
test('ranges, brackets, extensions, operators and names in front of a selection', () => {
  check(main("function Worse return A is (Bad'a); subtype S is B range Ok'b .. Worse;", "for I in B range Ok'b .. Worse loop null; end loop;"))
  check(main("type Row is array (Positive range <>) of A; procedure P (V : Row; W : B) is null;", "P ([Ok'u, Ok'u], Ok'b);"))
  check(main("type T1 is tagged record C1, C2 : A; end record; type T2 is new T1 with record C3, C4 : B; end record; V : T2;", "V := (T1 with Bad'u, Ok'u); V := (T1 with C3 => Bad'b, C4 => Ok'b);"))
  check(main("function \"&\" (L, R : B) return A is (Ok'a);", "X := Ok'u & Y; if Ok'u = Y & Y then null; end if;"))
  check("procedure Main is type A is (Ok, Bad); type B is (Bad, Ok); type R is record C : B; end record; function Ok return R is (C => Bad'b); Y : B; begin Y := Ok'f.C; if Y = Ok'f.C then null; end if; end Main;")
  check(main("T : array (1 .. 3) of A := (others => Ok'a);", "for E of T loop if E = Ok'a then E := Bad'a; end if; end loop; if (for some E of T => E = Bad'a) then null; end if;"))
  check(main("procedure P (V : Boolean) is null;", "P (Y in Bad'b .. Bad'b | Ok'b | Worse); P (X in Ok'a | Bad'a | Ok'a);"))
})
test("the function around decides about 'Result", () => check(main("function F (V : A) return A is (V) with Post => F'Result in Ok'a | Bad'a; function F (V : B) return B is (V) with Post => F'Result = Ok'b;")))
test('a component in a nested aggregate is no literal', () => {
  const text = 'procedure Main is type A is (Ok, Bad); type C is (Mid, One); type R is record D, Mid : A; end record; type T is array (A) of R; X : T := (Ok .. Bad => (D => Ok, Mid => Bad)); begin null; end Main;', u = declare(text, { doc: 'x', part: 'spec', origin: 'project' })
  assert.equal(new World([u], null).resolve(u).refs.get(u.tree.toks.findLastIndex(t => t.v === 'mid')).kind, 'component')
})
test('a loop whose range names its own parameter does not stop the module', () => {
  for (const loop of ['for I in Ok .. I loop', 'for I in I loop if I = Ok then null; end if;', "for I in I'Range loop if I = Ok then null; end if;", 'for I in 1 .. I loop if I = Ok then null; end if;', 'for M in M.A loop if M = Ok then null; end if;', 'for I in I loop case I is when Ok => null; end case;', 'for Ok in Ok .. Bad loop null;', 'for E of E loop if E = Ok then null; end if;']) {
    const u = declare(main('', `${loop} null; end loop;`), { doc: 'x', part: 'spec', origin: 'project' }); new World([u], null).resolve(u)
  }
  check(main('', "X := Ok'a;"))
})
test('hundreds of types with the same literals take no long time', () => {
  const n = 800, src = `package Regs is ${Array.from({ length: n }, (_, i) => `type F${i} is (Disable, Enable); for F${i} use (Disable => 0, Enable => 1); V${i} : F${i} := Disable;`).join(' ')} end Regs;`
  const u = declare(src, { doc: 'x', part: 'spec', origin: 'project' }), w = new World([u], null), t = performance.now(), { refs } = w.resolve(u), ms = performance.now() - t
  assert.equal(w.unsure.size, 0); const last = refs.get(u.tree.toks.findLastIndex(t => t.v === 'disable')); assert.equal(u.tree.toks[last.tok - 3].v, `f${n - 1}`); assert.ok(ms < 1000, `${ms} ms`)
})

const with_main = text => { const p = project('climate_station'); p.docs['main#body'] = text; return p }
test('rename changes only what means that literal, else it refuses', () => {
  const src = 'procedure Main is\n   type A is (Ok, Bad);\n   type B is (Ok, Worse);\n   X : A := Ok;\n   Y : B := Ok;\nbegin\n   if X = Ok and then Y = Ok then\n      Y := Ok;\n   end if;\nend Main;\n'
  const p = with_main(src), first = src.indexOf('Ok'), second = src.indexOf('Ok', first + 2), one = R.rename(p, library, 'main#body', first, 'Fine'), two = R.rename(p, library, 'main#body', second, 'Fine')
  assert.equal(one.next.docs['main#body'], src.replace('(Ok, Bad)', '(Fine, Bad)').replace('A := Ok', 'A := Fine').replace('X = Ok', 'X = Fine'))
  assert.equal(two.next.docs['main#body'], src.replace('(Ok, Worse)', '(Fine, Worse)').replace('B := Ok', 'B := Fine').replace('Y = Ok', 'Y = Fine').replace('Y := Ok', 'Y := Fine'))
  for (const r of [one, two]) assert.deepEqual(problems(r.next), [])
  const use = R.rename(p, library, 'main#body', src.indexOf('Y := Ok') + 5, 'Fine'); assert.equal(use.next.docs['main#body'], two.next.docs['main#body'])
  const vague = with_main(src.replace('Y := Ok;', 'X := A (Ok);')); assert.match(R.rename(vague, library, 'main#body', first, 'Fine').error, /overloaded, and it is not clear which one/)
  // an unclear Ok in a text that cannot mean the renamed one is no reason to refuse
  const far = project('climate_station'); far.docs['climate#spec'] = 'package Climate is\n   type S is (Ok, Off);\nend Climate;\n'; far.docs['main#body'] = 'procedure Main is\n   type A is (Ok, Bad);\n   type B is (Ok, Worse);\nbegin\n   if A (Ok) = Bad then\n      null;\n   end if;\nend Main;\n'
  const done = R.rename(far, library, 'climate#spec', far.docs['climate#spec'].indexOf('Ok'), 'Fine'); assert.equal(done.error, undefined); assert.match(done.next.docs['climate#spec'], /\(Fine, Off\)/); assert.equal(done.next.docs['main#body'], far.docs['main#body'])
})
