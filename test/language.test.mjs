// SPDX-License-Identifier: AGPL-3.0-or-later
// The Ada version of the parser, the formatter and the symbol model against the JavaScript one it replaced (test/reference/).  Where the two may differ: reference/differences.mjs.
// CORPUS=folder:folder adds Ada files, ROUNDS=20 makes the random part 20 times as long, SEED=7 makes it another one.
import test from 'node:test'
import v8 from 'node:v8'
import vm from 'node:vm'
import assert from 'node:assert/strict'
import * as OldSyntax from './reference/syntax.js'
import * as OldFormat from './reference/format.js'
import * as OldModel from './reference/model.js'
import { declarations } from './reference/differences.mjs'
import * as Syntax from '../src/ada/syntax.js'
import { ask } from '../src/ada/syntax.js'
import * as Format from '../src/ada/format.js'
import * as Model from '../src/ada/model.js'
import { compareWorlds } from './reference/worlds.mjs'
import { programs } from './reference/programs.mjs'
import { library, project, samples, corpus, damage, rubble, vary, swap, words, random } from './reference/corpus.mjs'

const files = [...samples(), ...corpus()], small = files.filter(([, s]) => s.length < 20000), WIDTHS = [24, 30, 41, 48, 57, 79, 88, 100, 120, 200]
const ROUNDS = +process.env.ROUNDS || 1, SEED = +process.env.SEED || 1, next = random(SEED), pick = l => l[next(l.length)]

/** Only a difference is turned into text, since there are many comparisons. */
function same(actual, expected, what, src) { if (JSON.stringify(actual) !== JSON.stringify(expected)) { try { assert.deepEqual(actual, expected) } catch (e) { e.message = `${what}\n${JSON.stringify(src.slice(0, 2000))}\n${e.message}`; throw e } } }
const sorted = o => Array.isArray(o) ? o.map(sorted) : o && typeof o === 'object' ? Object.fromEntries(Object.keys(o).sort().map(k => [k, sorted(o[k])])) : o
// Where the Ada version is right and the JavaScript one was not. Such texts have tests of their own below, and are not compared:
// a line feed as a character literal, a number of 80 or more characters, an underscore in an exponent.
const CORRECTED = /'\n'|\d[\w.#]{79}|[eE][+-]?\d+_\d/
/** Do edits keep each token? They have to be in the order of the text, and replace only white space, dashes of comments and the case of a word. */
const keepsTokens = (src, edits) => !edits || edits.every((e, i) => { const was = src.slice(e.from, e.to); return e.from <= e.to && (!i || edits[i - 1].to <= e.from) && (/^(?:\s|--)*$/.test(was) || was.toLowerCase() === e.insert) })
/** These separators were illegal characters. The reference gets blanks in their place, outside of strings and comments. */
function spaced(src) {
  if (!/[\v\x85\xa0]/.test(src)) return src
  const c = src.split(''); for (const e of OldSyntax.lex(src).errors) if (/^illegal character "[\v\x85\xa0]"$/.test(e.msg)) c[e.from] = ' '
  return c.join('')
}
function compare(name, text, widths, keep = -1) {
  if (CORRECTED.test(text)) return
  const src = spaced(text)
  if (src !== text) { same(Syntax.lex(text).errors, OldSyntax.lex(src).errors, `errors with other separators in ${name}`, text); same(Syntax.lex(text).toks, OldSyntax.lex(src).toks, `tokens with other separators in ${name}`, text) }
  const { tailBlank, ...lexed } = OldSyntax.lex(src); same(Syntax.lex(src), lexed, `lex ${name}`, src)
  same(sorted(Syntax.parse(src)), sorted(OldSyntax.parse(src)), `parse ${name}`, src)
  const d = declarations(OldModel.declare(src, {}), Model.declare(src, {})); if (d) assert.fail(`declarations of ${name}\n${JSON.stringify(src.slice(0, 2000))}\n${d}`)
  for (const w of widths) {
    const edits = Format.formatEdits(src, w, keep), old = OldFormat.formatEdits(src, w, keep), what = `format ${name} for ${w}, keeping ${keep}`
    assert.ok(keepsTokens(src, edits), `${what}: a token lost or doubled\n${JSON.stringify(src.slice(0, 2000))}`)
    if (keepsTokens(src, old)) same(edits, old, what, src)  // the reference loses or doubles some
  }
}

test('samples: same tokens, tree and layout at every width', () => {
  for (const [name, src] of files) compare(name, src, WIDTHS)
  const [, src] = samples()[0]; assert.deepStrictEqual(Syntax.parse(src), OldSyntax.parse(src), 'down to which properties exist')
})
test('varied samples: same tokens, tree and layout', () => {
  let laid = 0
  for (let i = 0; i < 700 * ROUNDS; i++) { const [name, src] = pick(small), s = vary(src, next).toWellFormed(); compare(`${name}, variation ${i} of seed ${SEED}`, s, [pick(WIDTHS)], next(3) ? -1 : next(s.length + 1)); if (Format.formatEdits(s)) laid++ }
  assert.ok(laid > 200, 'most variations can still be laid out')
})
test('an END in capitals that belongs to nothing', () => compare('END', 'package body A is\n   procedure P (X : T;\n   is begin null; end P;\nEND A;\nEND A;\n', WIDTHS))
test('damaged samples and rubble: same tokens, tree and errors', () => {
  for (let i = 0; i < 500 * ROUNDS; i++) { const [name, src] = pick(small), s = damage(src, next); compare(`${name}, damage ${i} of seed ${SEED}`, s, [pick(WIDTHS)], next(s.length + 1)) }
  for (let i = 0; i < 3000 * ROUNDS; i++) compare(`rubble ${i} of seed ${SEED}`, rubble(next).toWellFormed(), [pick(WIDTHS)])
})
test('every beginning of a sample, as it is while somebody types', () => {
  const [name, src] = samples().find(([n]) => /blink\/main\.adb/.test(n)); for (let i = 0; i <= src.length; i++) compare(`${name} up to ${i}`, src.slice(0, i), [48], i)
})
test('positions are those of JavaScript, beyond ASCII and beyond U+FFFF', () => {
  const src = 'procedure Größe is  --  ä ≤ 😀 weiter\n   𝒳 : String := "ä😀€" & Ω;C:Character:=\'€\';\nBEGIN\n   null; -- 😀\nEND GRÖSSE;\n'.replace('GRÖSSE', 'GRÖßE')
  const t = Syntax.parse(src); assert.deepEqual(t.errors, []); for (const x of t.toks) assert.equal(src.slice(x.from, x.to), x.s)
  assert.deepEqual(t.toks.filter(x => /[^\0-\x7f]/.test(x.s)).map(x => x.s), ['Größe', '𝒳', '"ä😀€"', 'Ω', "'€'", 'GRÖßE']); assert.equal(t.toks.find(x => x.s === 'Ω').col, 27)
  assert.equal(t.toks.find(x => x.v === 'is').trail[0].text, '--  ä ≤ 😀 weiter'); compare('Unicode', src, WIDTHS); assert.match(Format.format(src), /^end GRÖßE;$/m)
  assert.equal(Syntax.parse("procedure ΟΔΟΣ is begin null; end οδος;").errors.length, 0, 'a sigma at the end of a word'); assert.equal(Syntax.lex("'😀'").toks.length, 2 + 1, 'two UTF-16 units are not a character')
  assert.equal(Syntax.lex('a ~ b').errors[0].msg, 'illegal character "~"'); assert.equal(Syntax.lex('a \u00a7 b').errors[0].msg, 'illegal character "\u00a7"')
})
test('lower case is that of JavaScript for every character', () => {
  const bad = []; for (let c = 0xc0; c < 0x110000; c++) { if (c >= 0xd800 && c < 0xe000) continue; const x = 'a' + String.fromCodePoint(c) + 'B', src = `procedure ${x} is begin null; end ${x.toLowerCase()};`; if (c < 0x3000 || c > 0xa000 && c < 0xac00 || c > 0xf900 && c < 0x1f000) if (Syntax.parse(src).errors.length) bad.push(c.toString(16)) }
  assert.deepEqual(bad, [])
})
test('text nested too deeply is an error, and the module goes on', () => {
  const deep = n => `procedure P is begin X := ${'('.repeat(n)}1${')'.repeat(n)}; ${'if A then '.repeat(n)}null;${' end if;'.repeat(n)} end P;`
  compare('nested 150 times', deep(150), [79]); for (const n of [250, 50000]) { assert.match(Syntax.parse(deep(n)).errors[0].msg, /nested too deeply/); assert.equal(Format.formatEdits(deep(n)), null) }
  assert.equal(Format.format('X:=1;'), 'X := 1;\n')
})
test('every kind of nesting up to the limit and beyond, complete and cut off at each end', () => {
  const kinds = [['if A then ', ' end if;'], ['begin ', ' end;'], ['declare begin ', ' end;'], ['loop ', ' end loop;'], ['case X is when 1 => ', ' end case;'], ['select accept E; or when A => ', ' end select;'], ['accept E do ', ' end E;'], ['return X : T do ', ' end return;'], ['procedure P is begin ', ' end P;'], ['task body T is begin ', ' end T;'], ['generic package P is ', ' end P;'], ['private ', ''], ['separate (A) ', ''], ['generic ', ''], ['select ', ''], ['when ', '']]
  for (const [open, close] of kinds) for (const n of [1, 2, 9]) for (const k of new Set([n, n - 1, 0])) compare(`${k} of ${n} times ${open}`, `${open.repeat(n)}null;${close.repeat(k)}`, [79])
  for (const n of [1, 2, 9]) for (const k of new Set([n, n - 1, 0])) compare(`${k} of ${n} variants`, `type T is record ${'case A is when 1 => X : Y; '.repeat(n)}${'end case; '.repeat(k)}end record;`, [79])
  const errors = src => { const { value } = ask('parse', src); assert.equal(ask('format', src, [79, -1]).value === null, value.length > 0); return value.map(e => e[2]).join() }
  for (const [open, close] of kinds.filter(k => k[1])) for (const n of [99, 199, 250]) for (const k of [n, 0]) {
    const e = errors(`${open.repeat(n)}null;${close.repeat(k)}`), what = `${k} of ${n} times ${open}`
    if (n * (/^generic/.test(open) ? 2 : 1) > 200) assert.match(e, /nested too deeply/, what); else if (k) assert.ok(!/nested too deeply/.test(e), what); else assert.notEqual(e, '', what)
  }
  for (const end of ['select A; then', 'select A; then abort', 'not', 'not overriding', 'generic', 'private', 'for X use record', 'type T is record case', 'declare package P is when', 'end', 'end if', 'A : loop']) compare(`the text ends after ${end}`, end, [79])
})
test('layout writes each token once, also where the parser takes what is not legal', () => {
  // A with clause in a private part, and a colon behind `renames`, as they turn up while somebody types
  for (const [src, laid] of [
    ['package P is private with A; X : T; end P;', 'package P is\nprivate\n   with A;\n   X : T;\nend P;\n'],
    ['protected P is private limited with A; end P;', 'protected P is\nprivate\n   limited with A;\nend P;\n'],
    ['package P is private --  note\nwith A; end P;', 'package P is\nprivate  --  note\n   with A;\nend P;\n'],
    ['null renames: X;', 'null renames : X;\n'],
    ['private with A; package P is end P;', 'private with A;\npackage P is\nend P;\n'],
  ]) { assert.equal(Format.format(src), laid); assert.equal(Format.format(laid), laid) }
})
test('layout leaves a text alone if it would lose a token', () => {
  // Somebody is about to type the first `when`; the old version deleted what stands there instead.
  for (const src of ['X := (case Y is 1 => 2, when others => 3);', 'X := (case Y is : when 1 => 2);']) assert.deepEqual(Format.formatEdits(src), [])
  assert.equal(Format.format('X:=(case Y is when 1=>2,when others=>3);'), 'X := (case Y is when 1 => 2, when others => 3);\n')
})
test('an accept statement belongs to the entry with the same parameters', () => {
  const linked = (entries, code, name) => {                 // tokens of the spec that count as the same symbol as the first `name` of the accept statement
    const s = Model.declare(`package P is task T is ${entries} end T; end P;`, { part: 'spec' }), b = Model.declare(`package body P is task body T is begin ${code} end T; end P;`, { part: 'body' }), w = new Model.World([s, b], null)
    const at = (u, n, from = 0) => u.symbols.filter(x => x.name === n && x.tok >= from), mine = at(b, name)[0]; assert.ok(mine, name)
    return s.symbols.filter(x => x.kind === 'param' && w.canonical(x) === w.canonical(mine)).map(x => x.tok)
  }
  const a = src => Syntax.lex(`package P is task T is ${src} end T; end P;`).toks.flatMap((t, i) => t.s === 'A' ? [i] : [])
  const two = 'entry E (A, B : Integer); entry E (A : Integer);', none = 'entry E (A : Integer); entry E;'
  assert.deepEqual(linked(two, 'accept E (A : Integer) do null; end E;', 'A'), [a(two)[1]]); assert.deepEqual(linked(two, 'accept E (A, B : Integer) do null; end E;', 'A'), [a(two)[0]])
  assert.deepEqual(linked(none, 'accept E do <<L>> null; end E;', 'L'), []); assert.deepEqual(linked(none, 'accept E; accept E (A : Integer);', 'A'), a(none))
})
test('a text with a hundred thousand errors does not stop the module', () => {
  const l = Syntax.parse("\x01' ".repeat(100000)).errors; assert.equal(l.length, 100001); assert.ok(l.every((e, i) => !i || l[i - 1].from <= e.from)); assert.deepEqual(Syntax.parse('X := 1;').errors, [])
})
test('both kinds of parentheses count together when nested too deeply', () => {
  const deep = n => `X := ${'(['.repeat(n)}1${'])'.repeat(n)};`
  assert.deepEqual(Syntax.parse(deep(100)).errors, []); assert.deepEqual(Syntax.parse(deep(101)).errors.map(e => [e.from, e.msg]), [[5 + 200, 'nested too deeply']])
})
test('numbers of any length, and underscores in an exponent', () => {
  const long = `2#${Array(16).fill('1010').join('_')}#`, numbers = src => { const r = Syntax.lex(src); return [r.toks.filter(t => t.k === 'num').map(t => t.s), r.errors.map(e => e.msg)] }
  for (const n of [long, `16#${'F'.repeat(100000)}#`, '1'.repeat(300), '1E1_0', '1.5e-1_0_0', '16#1#E0_1']) assert.deepEqual(numbers(`X := ${n};`), [[n], []])
  assert.deepEqual(numbers('1E1_'), [['1E1'], ['illegal character "_"']]); assert.deepEqual(numbers('1E1__0'), [['1E1', '0'], ['illegal character "_"', 'illegal character "_"']])
  const problems = n => { const u = Model.declare(`procedure P is type T is range 0 .. ${long}; X : T := ${n}; begin null; end P;`, { part: 'body' }); return new Model.World([u], null).resolve(u).problems.map(p => p.code) }
  assert.deepEqual(problems(long), []); assert.deepEqual(problems(long.replace('#1', '#11')), ['range']); assert.deepEqual(problems('1E1_0'), []); assert.deepEqual(problems('9'.repeat(300000)), [])
})
test('a line feed is no character literal, and its line counts', () => {
  const r = Syntax.lex("X := '\n';\n\nY"); assert.deepEqual(r.errors, [{ from: 5, to: 6, msg: 'line break in character literal' }])
  assert.deepEqual(r.toks.map(t => [t.s, t.col]), [['X', 0], [':=', 2], ["'", 5], ["'", 0], [';', 1], ['Y', 0]])
  assert.deepEqual(Syntax.lex("X := T'\n('a');").errors, [])
})
test('the separators U+000B, U+0085 and U+00A0 are white space', () => {
  for (const c of ['\v', '\x85', '\xa0']) {
    const src = `X${c}:=${c}1;${c}--  a\n${c}Y := "${c}";`, blank = src.replaceAll(c, ' ')
    const places = s => Syntax.lex(s).toks.map(t => [t.k, t.from, t.to, t.col, t.blank]); assert.deepEqual(Syntax.parse(src).errors, []); assert.deepEqual(places(src), places(blank))
    assert.equal(Format.format(src), `X := 1;  --  a\nY := "${c}";\n`)
  }
  assert.equal(Syntax.lex('a \x86 b').errors[0].msg, 'illegal character "\x86"')
})
test('parentheses that overlap are an error, since no layout can be right', () => { assert.equal(Syntax.parse('X := A (B [1) + 2];').errors[0].msg, 'unexpected ")"'); assert.equal(Format.formatEdits('X := A (B [1) + 2];'), null) })

const part = f => f.endsWith('b') ? 'body' : 'spec', twice = l => [OldModel, Model].map(M => l.map(([src, meta]) => M.declare(CORRECTED.test(src) ? '' : spaced(src), meta)))
const crates = twice(library.crates.flatMap(c => Object.entries(c.specs).map(([file, src]) => [src, { crate: c.name, file, part: 'spec', origin: 'crate' }])))
const projects = [...library.projects.map(p => ({ ...p.src, ...Object.values(p.boards)[0] })), project].map(p => Object.entries(p).map(([f, src]) => [src, { doc: f, part: part(f), origin: 'project' }]))
const count = { texts: 0, unlike: 0 }
function meanings(name, docs, opt) {
  const [a, b] = twice(docs), r = compareWorlds(OldModel, Model, [...a, ...crates[0]], [...b, ...crates[1]], { next, ...opt })
  count.texts += r.texts; count.unlike += r.unlike
  assert.equal(r.error, null, `${name}\n${r.error}\n${r.error && docs.map(d => d[0]).join('\n')}`)
}
test('samples and a project full of overloads, generics and views: same meaning of every name, same problems', () => {
  for (const [i, docs] of projects.entries()) meanings(`project ${i}`, docs, { queries: 300, all: true, exact: docs !== projects.at(-1) })
  const l = files.filter(([, s]) => s.length < 60000).slice(94); for (let i = 0; i < l.length; i += 250) meanings(`corpus from ${i}`, l.slice(i, i + 250).map(([f, src]) => [src, { doc: f, part: part(f), origin: 'project' }]), { queries: 300, all: true })
  const w = new Model.World(projects.at(-1).map(([src, meta]) => Model.declare(src, meta)), null), codes = new Set(w.units.flatMap(u => w.resolve(u).problems.map(p => p.code)))
  assert.deepEqual([...codes].sort(), ['missing-with', 'no-member', 'no-param', 'no-unit', 'range', 'undefined'], 'the project reaches every kind of problem'); assert.ok(w.unsure.size && w.completion.size > 20)
})
test('projects with damaged texts and swapped names: same meaning, same problems', async () => {
  for (let i = 0; i < 250 * ROUNDS; i++) {
    const docs = pick([...projects, projects.at(-1), projects.at(-1)]).slice(), all = docs.flatMap(d => words(d[0])), how = next(4)
    for (let n = 1 + next(4); n > 0; n--) { const k = next(docs.length), [src, meta] = docs[k]; docs[k] = [(how > 1 ? swap(src, all, next) : how ? damage(src, next) : vary(src, next)).toWellFormed(), meta] }
    meanings(`round ${i} of seed ${SEED}`, docs, { queries: 20, resolve: docs.length }); if (i % 20 === 19) await new Promise(r => setImmediate(r))
  }
  assert.ok(count.unlike < count.texts / 25, `${count.unlike} of ${count.texts} texts differ`)
})
const partOf = s => /^(with [^;]*; *|use [^;]*; *|pragma [^;]*; *)*(package body|procedure|function)/.test(s) ? 'body' : 'spec'
/** The units in one world, and all problems of theirs. */
function world(units) {
  const us = units.map((s, i) => Model.declare(s, { doc: `unit ${i}`, part: partOf(s), origin: 'project' })), w = new Model.World(us, null)
  return { us, w, problems: us.flatMap(u => [...u.tree.errors.map(e => e.msg), ...w.resolve(u).problems.map(p => p.msg)]) }
}
test('correct programs of many constructs have no errors', () => {
  const bad = Object.entries(programs).map(([n, units]) => [n, world(units).problems]).filter(([, l]) => l.length); assert.deepEqual(bad, [])
})
test('mistakes next to these constructs are still found', () => {
  const wrong = (src, ...msgs) => assert.deepEqual(world([src]).problems, msgs, src)
  wrong('procedure M is begin goto K; <<L>> null; end M;', '"K" is undefined')
  wrong('procedure M is task T is entry S (A : Integer); end T; task body T is begin accept S (A : Integer) do if A = B then null; end if; end S; A := 1; end T; begin T.S (C => 1); end M;', '"B" is undefined', '"A" is undefined', '"S" has no parameter "C"')
  wrong('procedure M is begin null; exception when E : others => declare X : Integer := 1; begin X := Y; end; X := 2; when others => E := 1; end M;', '"Y" is undefined', '"X" is undefined', '"E" is undefined')
  wrong('procedure M is E : exception; begin raise E with Nam & "x"; end M;', '"Nam" is undefined')
  wrong('procedure M is type A is tagged record X : Integer; end record; type B is new A with record Y : Integer; end record; V : A; W : B := (V with Y => Z); begin null; end M;', '"Z" is undefined')
  wrong('procedure M is type A is record X : Integer; end record; type B is new A; V : B; begin V.Y := 1; end M;', '"Y" is not declared in "V"')
  wrong('procedure M is type T is private with Convention => C, Foo => Bar; begin null; end M;')
  wrong('procedure M is type Low is range 0 .. 9; procedure P (A : Low) is null; begin P (10); end M;', '10 is not in Low (0 .. 9)')
  wrong('procedure M is package A renames B; package B renames C; package C renames B; begin A.X := 1; end M;', '"X" is not declared in "A"')
  wrong('procedure M is package P is package Q is X : Integer; end Q; end P; use Q; use P; begin null; end M;', '"Q" is undefined')
})
test('only literals and operations of the parent type are handed down, and a use clause hides no undeclared name', () => {
  const wrong = (src, ...msgs) => assert.deepEqual(world([src]).problems, msgs, src)
  const p = 'procedure M is package P is type T is range 0 .. 9; type C is (Red, Green); procedure Other (X : Integer) is null; function F return T is (1); end P; type D is new P.T; V : D := F;'
  wrong(`${p} begin Other (3); V := Red; end M;`, '"Other" is undefined', '"Red" is undefined')
  for (const l of ['use Q;', 'package R renames Q; use R;', 'use all type Q.T;']) wrong(`procedure M is package Q renames Lost; ${l} begin null; end M;`, '"Lost" is undefined')
  wrong('procedure M is type R is record A : Integer; end record; for R use record A at 0 range 0 .. 31; B at 4 range 0 .. 31; end record; begin null; end M;', '"B" is not declared in "R"')
})
test('a type that extends one of a package that is not here may have any component and operation', () => {
  const own = k => `with Ada.Finalization; package P is type C is new Ada.Finalization.Controlled with ${k}; overriding procedure Finalize (X : in out C); procedure Mine (X : in out C); end P;`, rec = 'record N : Integer; end record'
  const calls = 'X.Finalize; X.Mine; X.N := 1; X.Initialize;', used = 'with Ada.Finalization; use Ada.Finalization; package P is type C is new Limited_Controlled with record N : Integer; end record; procedure Mine (X : in out C); end P;'
  for (const l of [[own(rec), `with P; procedure M is X : P.C; begin ${calls} end M;`], [own('null record'), 'with P; procedure M is X : P.C; begin X.Finalize; X.Mine; end M;'], [used, `with P; procedure M is X : P.C; begin ${calls} end M;`],
    [own(rec), 'with P; package Q is type D is new P.C with record K : Integer; end record; procedure Other (X : D); end Q;', `with Q; procedure M is X : Q.D; begin X.Other; X.K := 2; ${calls} end M;`]]) assert.deepEqual(world(l).problems, [], l.at(-1))
  const { us, w } = world([own(rec), 'with P; procedure M is X : P.C; begin X.N := Nn; end M;']), r = w.resolve(us[1]), n = us[1].tree.toks.findIndex(t => t.s === 'N')
  assert.equal(r.refs.get(n)?.name, 'N', 'its own components keep their meaning'); assert.deepEqual(r.problems.map(p => p.msg), ['"Nn" is undefined'])
  assert.deepEqual(world(['procedure M is type A is record N : Integer; end record; type C is new A; X : C; begin X.Finalize; X.N := 1; end M;']).problems, ['"Finalize" is not declared in "X"'])
})
test('an instance or renaming of something undeclared does not hide that, whatever is asked first', () => {
  const lost = ['"Lost" is undefined'], all = {
    'package P is new Lost.Count; use P;': lost, 'package P is new Lost; use P;': lost, 'package P renames Lost.Count; use P;': lost, 'package P renames Lost; use P;': lost, 'use P; package P is new Lost.Count;': lost,
    'package P is new Lost.Count; package Q renames Lost.Q; use P; use Q;': [...lost, ...lost], 'package Q renames Unknown.Q; use Q; package P is new Lost.Count; use P;': [],
  }
  const first = { nothing() {}, follow(w, u) { u.symbols.forEach(s => w.follow(s)) }, lookup(w, u) { u.scopes.forEach(s => w.lookup('Lost', s, u)) }, nameAt(w, u) { for (let k = u.tree.toks.length; k-- > 0;) w.nameAt(u, k) }, visible(w, u) { u.tree.toks.forEach((_, k) => w.visible(u, k)) } }
  for (const [text, want] of Object.entries(all)) for (const [what, ask] of Object.entries(first)) for (const M of want.length ? [Model, OldModel] : [Model]) {
    const u = M.declare(`with Unknown; procedure M is ${text} begin null; end M;`, { doc: 'm', part: 'body', origin: 'project' }), w = new M.World([u], null); ask(w, u)
    assert.deepEqual(w.resolve(u).problems.map(p => p.msg).filter(m => !/"Unknown"/.test(m)), want, `${text} after ${what}${M === OldModel ? ', JavaScript' : ''}`)
  }
})
test('a component clause for something that is no component names the components there are', () => {
  const near = src => { const { us: [u], w } = world([src]); return w.resolve(u).problems.map(p => [p.msg, p.owner.name, p.near]) }, use = 'use record Alhpa at 0 range 0 .. 31; Beta at 4 range 0 .. 31; end record;'
  const parts = 'record Alpha, Beta : Integer; end record;', want = [['"Alhpa" is not declared in "R"', 'R', ['Alpha', 'Beta']]]
  assert.deepEqual(near(`procedure M is type R is ${parts} for R ${use} begin null; end M;`), want)
  assert.deepEqual(near(`package P is type R is private; private type R is ${parts} for R ${use} end P;`), want)
  assert.deepEqual(near(`procedure M is type Q is ${parts} type R is new Q; for R ${use} begin null; end M;`), want)
  // Behind a type and a dot nothing is offered.
  const { us: [u], w } = world([`package P is type R is ${parts} end P;`]); assert.deepEqual(w.membersOf(u.symbols.find(s => s.name === 'R')), [])
})
test('a type of Interfaces hands down the same, whether a use clause makes it visible or not', () => {
  const wrong = (types, ...msgs) => assert.deepEqual(world([`with Interfaces; with Interfaces.C; with Ada.Text_IO; ${types} end P;`, 'with P; use P; procedure M is begin X := Shift_Left (1, 2); Finalise; end M;']).problems, msgs, types), strict = ['"X" is undefined', '"Finalise" is undefined']
  for (const t of ['package P is type U is new Interfaces.Unsigned_8;', 'use Interfaces; package P is type U is new Unsigned_8;', 'package P is use Interfaces; subtype S is Unsigned_8; type U is new S;', 'use Interfaces, Interfaces.C; package P is type U is new Unsigned_8; type I is new int;', 'package P is type I is new Interfaces.C.int;']) wrong(t, ...strict)
  // The type may come from a package about which nothing is known.
  for (const t of ['use Interfaces; use Ada.Text_IO; package P is type U is new Unsigned_8;', 'package P is type U is new Ada.Text_IO.Count;', 'package I renames Interfaces; use I; package P is type U is new Unsigned_8;']) assert.ok(!world([`with Interfaces; with Ada.Text_IO; ${t} end P;`, 'with P; use P; procedure M is begin X := 1; end M;']).problems.includes('"X" is undefined'), t)
})
test('thousands of derived types neither overflow the stack nor stall', () => {
  const list = f => Array.from({ length: 1500 }, (_, i) => f(i)).join(' ')
  assert.equal(world([`procedure M is ${list(i => `type T${i} is new U${i};`)} begin X := 1; end M;`]).problems.length, 1501)
  assert.equal(world([`procedure M is type T0 is (A, B); ${list(i => `type T${i + 1} is new T${i};`)} begin ${list(i => `X${i} := 1;`)} end M;`]).problems.length, 1500)
})
test('a handler keeps its name while the text around it is not complete', () => assert.deepEqual(world(['procedure M is begin if exception when E : others => Put (E); end M;']).problems.filter(m => /"E"/.test(m)), []))
test('a call means the overload with fitting types, even if there are only bodies', () => {
  const { us: [u], w } = world(['procedure M is procedure P (X : Boolean) is begin null; end P; procedure P (X : Integer) is begin null; end P; begin P (1); P (True); end M;'])
  const T = u.tree.toks, refs = w.resolve(u).refs, l = [...T.keys()].filter(k => T[k].v === 'p').map(k => refs.get(k).tok), [first, second] = [l[0], l[2]]
  assert.deepEqual(l.slice(-2), [second, first]); assert.equal(w.unsure.size, 0)
})
test('a unit is meant although a package that is used declares the same name', () => {
  const { us, w } = world(programs.hides_package), T = us[1].tree.toks, refs = w.resolve(us[1]).refs
  assert.deepEqual([...T.keys()].filter(k => T[k].v === 'stack').map(k => refs.get(k).kind), ['package', 'package', 'package', 'type', 'package'])
})
test('a world that is not there is named in the error', () => { for (const n of [0, 60000]) assert.throws(() => Syntax.ask('withed', '', [n, 0]), new RegExp(`no world ${n}`)) })
test('texts and worlds nobody refers to any more leave the module', async () => {
  v8.setFlagsFromString('--expose-gc'); const gc = vm.runInNewContext('gc')
  const size = () => Syntax.language.x.memory.buffer.byteLength, src = project['kinds.adb'], turn = async n => { for (let i = 0; i < n; i++) { new Model.World([Model.declare(src + '--' + i, { part: 'body' })], null); if (i % 50 === 49) { gc(); await new Promise(r => setImmediate(r)) } } }
  await turn(300); const before = size(); await turn(1500); assert.equal(size(), before)
})
