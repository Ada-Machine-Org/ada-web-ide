// SPDX-License-Identifier: AGPL-3.0-or-later
// The Ada version of the parser, the formatter and the symbol model against the JavaScript one it replaced (test/reference/).
// CORPUS=folder:folder adds Ada files, ROUNDS=20 makes the random part 20 times as long, SEED=7 makes it another one.
import test from 'node:test'
import v8 from 'node:v8'
import vm from 'node:vm'
import assert from 'node:assert/strict'
import * as OldSyntax from './reference/syntax.js'
import * as OldFormat from './reference/format.js'
import * as OldModel from './reference/model.js'
import { flat } from './reference/flat.mjs'
import * as Syntax from '../src/ada/syntax.js'
import * as Format from '../src/ada/format.js'
import * as Model from '../src/ada/model.js'
import { compareWorlds } from './reference/worlds.mjs'
import { library, project, samples, corpus, damage, rubble, vary, swap, words, random } from './reference/corpus.mjs'

const files = [...samples(), ...corpus()], small = files.filter(([, s]) => s.length < 20000), WIDTHS = [24, 30, 41, 48, 57, 79, 88, 100, 120, 200]
const ROUNDS = +process.env.ROUNDS || 1, SEED = +process.env.SEED || 1, next = random(SEED), pick = l => l[next(l.length)]

/** Only a difference is turned into text, since there are many comparisons. */
function same(actual, expected, what, src) { if (JSON.stringify(actual) !== JSON.stringify(expected)) { try { assert.deepEqual(actual, expected) } catch (e) { e.message = `${what}\n${JSON.stringify(src.slice(0, 2000))}\n${e.message}`; throw e } } }
const sorted = o => Array.isArray(o) ? o.map(sorted) : o && typeof o === 'object' ? Object.fromEntries(Object.keys(o).sort().map(k => [k, sorted(o[k])])) : o
function compare(name, src, widths, keep = -1) {
  const { tailBlank, ...lexed } = OldSyntax.lex(src); same(Syntax.lex(src), lexed, `lex ${name}`, src)
  same(sorted(Syntax.parse(src)), sorted(OldSyntax.parse(src)), `parse ${name}`, src)
  same(flat(Model.declare(src, {})), flat(OldModel.declare(src, {})), `declarations of ${name}`, src)
  for (const w of widths) same(Format.formatEdits(src, w, keep), OldFormat.formatEdits(src, w, keep), `format ${name} for ${w}, keeping ${keep}`, src)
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
test('parentheses that overlap are an error, since no layout can be right', () => { assert.equal(Syntax.parse('X := A (B [1) + 2];').errors[0].msg, 'unexpected ")"'); assert.equal(Format.formatEdits('X := A (B [1) + 2];'), null) })

const part = f => f.endsWith('b') ? 'body' : 'spec', twice = l => [OldModel, Model].map(M => l.map(([src, meta]) => M.declare(src, meta)))
const crates = twice(library.crates.flatMap(c => Object.entries(c.specs).map(([file, src]) => [src, { crate: c.name, file, part: 'spec', origin: 'crate' }])))
const projects = [...library.projects.map(p => ({ ...p.src, ...Object.values(p.boards)[0] })), project].map(p => Object.entries(p).map(([f, src]) => [src, { doc: f, part: part(f), origin: 'project' }]))
function meanings(name, docs, opt) {
  const [a, b] = twice(docs), r = compareWorlds(OldModel, Model, [...a, ...crates[0]], [...b, ...crates[1]], { next, ...opt })
  assert.equal(r.error, null, `${name}\n${r.error}\n${r.error && docs.map(d => d[0]).join('\n')}`)
}
test('samples and a project full of overloads, generics and views: same meaning of every name, same problems', () => {
  for (const [i, docs] of projects.entries()) meanings(`project ${i}`, docs, { queries: 300, all: true })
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
})
test('texts and worlds nobody refers to any more leave the module', async () => {
  v8.setFlagsFromString('--expose-gc'); const gc = vm.runInNewContext('gc')
  const size = () => Syntax.language.x.memory.buffer.byteLength, src = project['kinds.adb'], turn = async n => { for (let i = 0; i < n; i++) { new Model.World([Model.declare(src + '--' + i, { part: 'body' })], null); if (i % 50 === 49) { gc(); await new Promise(r => setImmediate(r)) } } }
  await turn(300); const before = size(); await turn(1500); assert.equal(size(), before)
})
