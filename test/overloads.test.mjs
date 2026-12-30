// SPDX-License-Identifier: AGPL-3.0-or-later
// Subprograms of the same name in several scopes: the arguments decide which one is meant, else the call is not clear.
import test from 'node:test'
import assert from 'node:assert/strict'
import { declare, World } from '../src/ada/model.js'
import { project, problems, library } from './helpers.mjs'
import * as R from '../src/ada/refactor.js'

/** Put'p stands for a Put that means the one declared in unit P, Put'm for one of Main, and so on; Put'u for one that is not clear, V'p for a parameter of a subprogram in P. */
function check(...texts) {
  const read = texts.map(t => { const marks = []; let cut = 0; return { text: t.replace(/\b(Put|Get|V|C)'([mpqru])\b/g, (m, n, w, at) => { marks.push([at - cut, w]); cut += 2; return n }), marks } })
  const us = read.map(({ text }, i) => declare(text, { doc: `unit ${i}`, part: /package body/.test(text) ? 'body' : 'spec', origin: 'project' })), w = new World(us, null), wrong = []
  us.forEach((u, i) => {
    const { text, marks } = read[i]; assert.deepEqual(u.tree.errors, [], text)
    const { refs, problems } = w.resolve(u); assert.deepEqual(problems.map(p => p.msg), [])
    for (const [at, want] of marks) {
      const k = u.tree.toks.findIndex(t => t.from === at), s = refs.get(k), got = w.unsure.has(u.tree.toks[k]) ? 'u' : !s ? '-' : w.canonical(s).unit.name[0].toLowerCase()
      if (got !== want) wrong.push(`${got}, not ${want}: ${text.slice(Math.max(0, at - 60), at)}<<${text.slice(at, at + 30)}`)
    }
  })
  assert.deepEqual(wrong, [])
}
const P = 'package P is type A is (Ok, Bad); procedure Put (V : A); end P;', Q = 'package Q is type B is (On, Off); procedure Put (V : B); end Q;'
const main = (declarations, statements = 'null;') => `with P, Q; use P, Q; procedure Main is ${declarations} begin ${statements} end Main;`

test('the type of the argument decides between used packages', () => {
  for (const l of [[P, Q], [Q, P]]) check(...l, main('X : A; Y : B; type R is record C : B; end record; Z : R; T : array (1 .. 2) of B; type Row is array (A) of B; W : Row; function F (N : Integer) return B is (On); N : Integer;', `
    Put'p (Ok); Put'q (On); Put'p (X); Put'q (Y); Put'p (V'p => Bad); Put'q (V'q => Off); Put'q (Z.C); Put'q (T (1)); Put'q (W (Ok)); Put'q (F (1)); Put'q (F (N => 2)); Put'p (A'(Ok)); Put'q (B (Y)); P.Put'p (Ok); Q.Put'q (On);`))
})
test('what the arguments do not tell stays unclear', () => check(P, Q, main('N : Integer;', `
  Put'u (A'Val (N)); Put'u ((if N = 1 then On else Off)); Put'u (B'First);`)))
test('numbers, strings, operators, access and attributes', () => {
  check('package P is type Ptr is access Integer; procedure Put (V : Integer); procedure Get (V : Ptr); end P;', 'package Q is type T is record C : Integer; end record; procedure Put (V : Boolean); procedure Get (V : Integer); end Q;',
    main('N, M : Integer; L : Boolean; X : Ptr; S : Integer range 1 .. 5;', "Put'p (1); Put'q (True); Put'p (N); Put'q (L); Put'u (N = M); Put'u (N + M); Put'u (N'Valid); Get'u (X.all); Get'p (X); Get'q (N); Get'q (1); Put'p (S);"))
  check("package P is type D is ('I', 'V'); procedure Put (V : D); end P;", 'package Q is procedure Put (V : Character); end Q;', main('', "Put'u ('I');"))
})
test('number and names of arguments, functions and defaults', () => check('package P is procedure Put (V : Integer; W : Integer := 0); function Get return Integer; end P;', 'package Q is procedure Put (C, D, E : Integer); procedure Put (X : Boolean); function Get (V : Integer) return Integer; end Q;', main('N : Integer := Get\'p;', `
  Put'p (1); Put'p (1, 2); Put'q (1, 2, 3); Put'p (V'p => 1); Put'q (C'q => 1, D => 2, E => 3); N := Get'q (1); N := Get'q (Get'p); Put'p (Get'q (Get'p), Get'p);`)))
test('a statement calls a procedure, an expression a function', () => check('package P is procedure Put (V : Integer); procedure Get; end P;', 'package Q is type T is array (1 .. 3) of Integer; function Put (V : Integer) return Integer; function Get return T; end Q;', main('N : Integer;', "Put'p (1); N := Put'q (1); Get'p; N := Get'q (1); if Put'q (N) = 1 then Put'p (N); end if; Put'p (Put'u (1));")))
test('names of components follow the overload', () => check('package P is type A is record C : Integer; end record; procedure Put (V : A; N : Integer); end P;', 'package Q is type B is record C : Integer; end record; procedure Put (V : B); end Q;',
  main('', "Put'p ((C'p => 1), 1); Put'q ((C'q => 1)); Put'q (V'q => (C'q => 1));")))
test('scopes around: a declaration hides only one with the same types', () => {
  check(P, Q, main("procedure Put (V : Integer) is null; procedure Inner is procedure Put (V : A) is null; begin Put'm (Ok); Put'm (1); Put'q (On); end Inner;", "Put'p (Ok); Put'm (1); Put'q (On);"))
  check(P, "package body P is procedure Put (V : A) is begin Put'p (V); end Put; end P;")
  check(P, 'with P; package Q is subtype S is P.A; procedure Put (V : S); end Q;', "with P; use P; package R is procedure Put (V : A); end R;", "with P, Q; use P; package body R is procedure Put (V : A) is begin Put'r (V); end Put; end R;")
  check(P, 'with P; package Q is subtype S is P.A; procedure Put (V : S); end Q;', main('', "Put'u (Ok);"))
  check('package P is procedure Put; end P;', 'package Q is type B is (On); procedure Put (V : B); end Q;', main("procedure Put is null; X : Integer;", "Put'm; Put'q (On);"))
})
test('derived types bring their operations along', () => check(P, Q, "with P, Q; use Q; procedure Main is type D is new P.A; X : D; begin Put'p (X); Put'q (On); end Main;"))
test('places that are no calls', () => check('package P is procedure Put; function Get return Integer; end P;', 'package Q is procedure Put (V : Integer); function Get return Integer; end Q;',
  main("type Ptr is access procedure; X : Ptr := Put'u'Access; procedure Two renames Put'u; generic with procedure Act; package G is end G; package I is new G (Act => Put'u); package J is new G (Put'u); N : Integer := Get'u;", "Put'p; Put'q (1);")))
test("'Result belongs to the function around", () => check('package P is type A is (Ok, Bad); function Get (V : A) return Integer; end P;', "with P; use P; package Q is type B is (On, Off); function Get (V : B) return Integer with Post => Get'q'Result = 1; end Q;"))
test('class-wide and formal types never decide by their name', () => {
  check('package P is type T is tagged record F : Integer; end record; procedure Put (V : T\'Class); end P;', 'package Q is type B is (On, Off); procedure Put (V : B); end Q;', main("type D is new T with null record; X : D;", "Put'p (X); Put'q (On);"))
  check('package P is type A is (Ok, Bad); procedure Put (V : A); end P;', 'package Q is type B is (On, Off); procedure Put (V : B); generic type E is private; package G is function Item return E; end G; end Q;', main('package I is new G (A);', "Put'u (I.Item);"))
})
test('deeply nested calls take no long time and do not overflow the stack', () => {
  const time = n => {      // more than 100 are a syntax error
    const u = [P.replace('end P', 'function Get (V : A) return A; end P'), Q.replace('end Q', 'function Get (V : B) return B; end Q'), main('X : A;', `X := ${'Get ('.repeat(n)}X${')'.repeat(n)};`)].map((t, i) => declare(t, { doc: `u${i}`, part: 'spec', origin: 'project' })), t = performance.now()
    new World(u, null).resolve(u[2]); return performance.now() - t
  }
  const ms = time(99); assert.ok(ms < 1000, `${ms} ms`); time(3000)
})

// ---- Rename ----
const made = docs => { const p = project('climate_station'); p.docs = docs; p.crates = []; return p }
const SPEC = (n, t, l) => `package ${n} is\n   type ${t} is (${l});\n   procedure Put (V : ${t});\nend ${n};\n`, BODY = (n, t) => `package body ${n} is\n   procedure Put (V : ${t}) is\n   begin\n      null;\n   end Put;\nend ${n};\n`
const two = statements => made({ 'p#spec': SPEC('P', 'A', 'Ok, Bad'), 'p#body': BODY('P', 'A'), 'q#spec': SPEC('Q', 'B', 'On, Off'), 'q#body': BODY('Q', 'B'), 'main#body': `with P;\nwith Q;\nuse P, Q;\nprocedure Main is\n   N : Integer := 1;\nbegin\n   ${statements}\nend Main;\n` })
const at = (p, doc, needle = 'Put') => p.docs[doc].indexOf(needle), rename = (p, doc, opt, to = 'Show') => R.rename(p, library, doc, at(p, doc), to, opt)

test('rename changes only the calls that mean this overload', () => {
  const p = two('Put (Ok);\n   Put (On);\n   Put (V => Bad);'), one = rename(p, 'p#spec'), other = rename(p, 'q#spec')
  assert.equal(one.error, undefined); assert.match(one.next.docs['main#body'], /Show \(Ok\);\s+Put \(On\);\s+Show \(V => Bad\);/); assert.equal(one.next.docs['q#spec'], p.docs['q#spec']); assert.equal(one.count, 5)
  assert.equal(other.error, undefined); assert.match(other.next.docs['main#body'], /Put \(Ok\);\s+Show \(On\);\s+Put \(V => Bad\);/); assert.equal(other.next.docs['p#body'], p.docs['p#body'])
  for (const r of [one, other]) { assert.deepEqual(problems(r.next).filter(x => x.severity === 'error'), []); assert.equal(r.overloads, 1) }
})
test('rename refuses where a call is not clear, but not for one that is out of reach', () => {
  const p = two("Put (A'Val (N));\n   Put (On);"); for (const d of ['p#spec', 'q#spec']) assert.match(rename(p, d).error, /overloaded, and it is not clear which one/)
  assert.equal(rename(p, 'p#spec').overloads, 1)
  p.docs['far#spec'] = 'package Far is\n   procedure Put;\nend Far;\n'; p.docs['far#body'] = 'package body Far is\n   procedure Put is null;\nend Far;\n'
  const r = rename(p, 'far#spec'); assert.equal(r.error, undefined); assert.equal(r.overloads, 0); assert.equal(r.next.docs['main#body'], p.docs['main#body'])
})
test('rename of a parameter refuses where a call that names it is not clear', () => {
  const V = (st, d) => { const p = two(st); return R.rename(p, library, d, at(p, d, 'V :'), 'Item') }
  for (const d of ['p#spec', 'q#spec', 'p#body']) for (const st of ["Put (V => A'Val (N));", 'Put (V => 1);', "Put\n     (V => A'Val (Integer'(N)));"]) assert.match(V(st, d).error, /Put is overloaded, and it is not clear which one Main means/, `${d} ${st}`)
  const r = V("Put (V => Ok);\n   Put (V => On);\n   Put (A'Val (N));", 'p#spec'); assert.equal(r.error, undefined); assert.match(r.next.docs['main#body'], /Put \(Item => Ok\);\s+Put \(V => On\);\s+Put \(A'Val \(N\)\);/)
  const more = two("Put (Integer (N), V => A'Val (N));"); for (const d of ['p#spec', 'q#spec']) more.docs[d] = more.docs[d].replace('(V :', '(K : Integer; V :'); for (const d of ['p#body', 'q#body']) delete more.docs[d]
  for (const d of ['p#spec', 'q#spec']) assert.match(R.rename(more, library, d, at(more, d, 'V :'), 'Item').error, /not clear which one/)
  const far = two("Put (V => A'Val (N));"); far.docs['far#spec'] = 'package Far is\n   procedure Put (V : Integer);\nend Far;\n'; assert.equal(R.rename(far, library, 'far#spec', at(far, 'far#spec', 'V :'), 'Item').error, undefined)
})
test('rename takes all overloads along if that is wanted', () => {
  const p = two("Put (A'Val (N));\n   Put (On);\n   Put (Ok);"); p.docs['far#spec'] = 'package Far is\n   procedure Put;\nend Far;\n'
  for (const d of ['p#spec', 'q#spec']) {
    const r = rename(p, d, { overloads: true }); assert.equal(r.error, undefined); assert.equal(r.overloads, 1); assert.equal(r.count, 9)
    for (const x of ['p#spec', 'p#body', 'q#spec', 'q#body', 'main#body']) assert.equal(r.next.docs[x], p.docs[x].replaceAll('Put', 'Show'))
    assert.equal(r.next.docs['far#spec'], p.docs['far#spec'])
  }
  const s = made({ 'main#body': 'procedure Main is\n   procedure Put (V : Integer) is null;\n   procedure Put (V : Boolean) is null;\n   type A is (Ok, Bad);\n   type B is (Ok, Off);\n   X : A := Ok;\n   Y : B := Ok;\nbegin\n   Put (1);\n   Put (True);\nend Main;\n' }), r = rename(s, 'main#body', { overloads: true })
  assert.equal(r.next.docs['main#body'], s.docs['main#body'].replaceAll('Put', 'Show')); assert.equal(rename(s, 'main#body').count, 2)
  const l = R.rename(s, library, 'main#body', at(s, 'main#body', 'Ok'), 'Fine', { overloads: true }); assert.equal(l.next.docs['main#body'], s.docs['main#body'].replaceAll('Ok', 'Fine'))
})
test('an overload that cannot be renamed keeps an unclear call from being guessed', () => {
  const p = two('Put (N + 1);'); p.docs['main#body'] = p.docs['main#body'].replace('with P;', 'with Ada.Text_IO; use Ada.Text_IO;\nwith P;'); assert.match(rename(p, 'p#spec', { overloads: true }).error, /not clear which one/)
  const t = two('Put ("x");'); t.docs['main#body'] = t.docs['main#body'].replace('with P;', 'with Ada.Text_IO; use Ada.Text_IO;\nwith P;'); assert.match(rename(t, 'p#spec').error, /not clear which one/)
})
