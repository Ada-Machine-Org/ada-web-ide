// SPDX-License-Identifier: AGPL-3.0-or-later
// The Ada version of the parser, the formatter and the declaration pass against the JavaScript one it replaced (test/reference/).
// CORPUS=folder:folder adds Ada files, ROUNDS=20 makes the random part 20 times as long, SEED=7 makes it another one.
import test from 'node:test'
import assert from 'node:assert/strict'
import * as OldSyntax from './reference/syntax.js'
import * as OldFormat from './reference/format.js'
import * as OldModel from './reference/model.js'
import { flat } from './reference/flat.mjs'
import * as Syntax from '../src/ada/syntax.js'
import * as Format from '../src/ada/format.js'
import { declare } from '../src/ada/model.js'
import { samples, corpus, damage, rubble, vary, random } from './reference/corpus.mjs'

const files = [...samples(), ...corpus()], small = files.filter(([, s]) => s.length < 20000), WIDTHS = [24, 30, 41, 48, 57, 79, 88, 100, 120, 200]
const ROUNDS = +process.env.ROUNDS || 1, SEED = +process.env.SEED || 1, next = random(SEED), pick = l => l[next(l.length)]

/** Only a difference is turned into text, since there are many comparisons. */
function same(actual, expected, what, src) { if (JSON.stringify(actual) !== JSON.stringify(expected)) { try { assert.deepEqual(actual, expected) } catch (e) { e.message = `${what}\n${JSON.stringify(src.slice(0, 2000))}\n${e.message}`; throw e } } }
const sorted = o => Array.isArray(o) ? o.map(sorted) : o && typeof o === 'object' ? Object.fromEntries(Object.keys(o).sort().map(k => [k, sorted(o[k])])) : o
function compare(name, src, widths, keep = -1) {
  const { tailBlank, ...lexed } = OldSyntax.lex(src); same(Syntax.lex(src), lexed, `lex ${name}`, src)
  same(sorted(Syntax.parse(src)), sorted(OldSyntax.parse(src)), `parse ${name}`, src)
  same(flat(declare(src, {})), flat(OldModel.declare(src, {})), `declarations of ${name}`, src)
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
