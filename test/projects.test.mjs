// SPDX-License-Identifier: AGPL-3.0-or-later
// The analysis of projects and the refactorings in Ada against the JavaScript ones they replaced (test/reference/project.js, refactor.js, targets.js).
// Where the two may differ: `corrected` in reference/projects.mjs; each such case has a test here.
// ROUNDS=20 makes the random part 20 times as long, SEED=7 makes it another one.
import test from 'node:test'
import v8 from 'node:v8'
import vm from 'node:vm'
import assert from 'node:assert/strict'
import * as OldRefactor from './reference/refactor.js'
import * as OldProject from './reference/project.js'
import * as OldTargets from './reference/targets.js'
import * as OldPieces from './reference/pieces.js'
import * as Model from '../src/ada/model.js'
import * as R from '../src/ada/refactor.js'
import * as Project from '../src/platform/project.js'
import * as Targets from '../src/platform/targets.js'
import { lex, language } from '../src/ada/syntax.js'
import { format } from '../src/ada/format.js'
import { unitOfFile } from '../src/platform/names.js'
import { library, project, NAMES, fullAnalysis } from './helpers.mjs'
import { analyses, both, corrected, difference, fixes, found, actions } from './reference/projects.mjs'
import { project as mixed, damage, vary, swap, words, random } from './reference/corpus.mjs'

const ROUNDS = +process.env.ROUNDS || 1, SEED = +process.env.SEED || 1, next = random(SEED), pick = l => l[next(l.length)], breathe = () => new Promise(r => setImmediate(r))
const PROFILES = ['light', 'light-tasking', 'embedded'], CHOICES = [['pico'], ['pico', 'uno'], ['pico', 'uno', 'esp32c3'], ['esp32c3'], []]
/** A project from files by name; laid: with the layout of the editor. */
const from = (files, laid) => ({ name: 'Main', targets: ['pico'], profile: 'light', crates: [], docs: Object.fromEntries(Object.entries(files).map(([f, s]) => [Project.docId(unitOfFile(f), f.endsWith('s') ? 'spec' : 'body'), laid ? format(s) ?? s : s])) })
const samples = Object.keys(NAMES).map(n => project(n)), specs = library.crates.map(c => from(c.specs)), meanings = from(mixed), laid = from(mixed, true), all = [...samples, meanings, laid, ...specs]
const main = (text, more = {}) => ({ name: 'Main', targets: ['pico'], profile: 'light', crates: [], docs: { 'main#body': text, ...more } })

const reasons = {}, tally = { plans: 0, made: 0 }
/** One refactoring both ways: equal, or different for a listed reason. */
function check(kind, p, a, what) {
  const r = both(kind, p, library, a), d = difference(r.was, r.now), why = d && corrected(kind, p.docs[a.doc], r, a.name); tally.plans++; if (!r.now.error) tally.made++
  if (why) reasons[why] = (reasons[why] || 0) + 1
  else if (d) assert.fail(`${kind} ${JSON.stringify(a)} in ${what}\n${d}\n${JSON.stringify(p.docs)}`)
}
/** Somewhere to refactor: mostly at a name, a literal or around statements. */
function somewhere(p, doc, kind, k) {
  const s = p.docs[doc], T = lex(s).toks, t = T[k] || { from: next(s.length + 1), to: s.length }, end = T.slice(k).findIndex((x, i) => x.v === ';' && !next(2) || i > 60)
  const known = words(Object.values(p.docs).join('\n')), own = Object.keys(p.docs).map(d => d.replace(/[@#].*/, ''))
  return { doc, pos: next(8) ? t.from : next(s.length + 1), to: kind === 'procedure' && end >= 0 ? T[k + end].to : t.to, flag: !next(2), name: next(3) ? pick(['Fresh', 'New_One', 'Zz']) : pick(['loop', 'a__b', '1x', 'Ada', '', pick(known).split('.').pop()]), target: pick(['Helpers', 'A.B', 'Board', 'Machine', '', ...own, ...own]) }
}
function broken(p) {
  const docs = { ...p.docs }, ids = Object.keys(docs), vocabulary = Object.values(docs).flatMap(words), how = next(4)
  for (let n = 1 + next(3); n > 0; n--) { const d = pick(ids); docs[d] = (how > 1 ? swap(docs[d], vocabulary, next) : how ? damage(docs[d], next) : vary(docs[d], next)).toWellFormed() }
  if (!next(4)) docs[pick(ids)] = pick(Object.values(docs)); if (!next(6) && ids.length > 1) delete docs[pick(ids)]
  return { ...p, docs, targets: pick(CHOICES), profile: pick(PROFILES), crates: next(3) ? p.crates : ['cortex_m', 'bme280'] }
}

test('samples and crate specs: same analysis for every choice of boards and profile', () => {
  for (const [i, p] of all.entries()) for (const targets of CHOICES) for (const profile of i < 6 ? PROFILES : ['light']) for (const full of [false, true]) assert.equal(analyses({ ...p, targets, profile }, library, full), null, `project ${i}, ${targets}, ${profile}`)
})
test('damaged projects and swapped names: same analysis', async () => {
  for (let i = 0; i < 120 * ROUNDS; i++) { const p = broken(pick(all)), d = analyses(p, library, !next(3)); assert.equal(d, null, `round ${i} of seed ${SEED}\n${d}\n${d && JSON.stringify(p)}`); if (i % 20 === 19) await breathe() }
})
test('the rules about boards, profiles and crates are the same', () => {
  for (const ids of [...CHOICES, ['uno'], ['uno', 'esp32c3'], ['esp32c3', 'pico']]) for (const profile of PROFILES) {
    assert.deepEqual(Targets.presetCrates(ids, profile), OldTargets.presetCrates(ids, profile)); assert.equal(Targets.clampProfile(profile, ids), OldTargets.clampProfile(profile, ids))
    const a = Targets.profileLimit(ids), b = OldTargets.profileLimit(ids); assert.deepEqual([a.max, a.by?.id], [b.max, b.by?.id])
  }
  assert.deepEqual(Targets.TARGETS, OldTargets.TARGETS, 'the data did not change')
  for (const p of all) for (const crates of [[], library.crates.map(c => ({ files: Object.fromEntries(Object.keys(c.specs).map(f => [f, 'text'])), ...c }))]) { assert.equal(difference(OldProject.clashes(p, crates), Project.clashes(p, crates)), null) }
})
test('signatures, comments and places of every declaration are the same', () => {
  let n = 0
  for (const p of all) for (const [doc, src] of Object.entries(p.docs)) for (const s of Model.declare(src, { doc, ...Project.docInfo(doc), origin: 'project' }).symbols) {
    n++; for (const f of ['signature', 'docOf']) {
      const was = OldPieces[f](s), now = Model[f](s); if (was === now) continue
      // The comment at the top of a file is found behind the version of Ada, too; the JavaScript knew it only as the first thing in the text.
      const bare = src.replace(/^(--  SPDX.*\n)?pragma Ada_\d+;\n\n/, ''); assert.ok(s === s.unit.main && bare !== src, `${f} of ${s.name} in ${doc}`)
      assert.equal(now, OldPieces[f](Model.declare(bare, { doc, ...Project.docInfo(doc), origin: 'project' }).main), `${f} of ${s.name} in ${doc}`)
    }
    assert.equal(Model.whereIs(s.unit, s.from), OldPieces.whereIs(s.unit, s.from), `place of ${s.name} in ${doc}`)
  }
  for (const l of ['0', '1_000', '16#FF#', '2#1010#e3', '1E3', '1.5', '', 'x', '9007199254740993']) assert.deepEqual(Model.num(l), OldPieces.num(l), l)
  assert.ok(n > 1000, `${n} declarations`)
})
test('what the cursor finds is the same everywhere', () => {
  for (const p of [...samples, meanings, ...specs]) { const a = OldRefactor.fullAnalysis(p, library), b = fullAnalysis(p, library); for (const [doc, s] of Object.entries(p.docs)) for (let pos = next(9); pos <= s.length; pos += 1 + next(60)) { const r = found(a, b, doc, pos); assert.equal(difference(r.was, r.now), null, `${doc} at ${pos}`) } }
})
for (const kind of Object.keys(actions)) test(`samples and crate specs: ${kind} makes the same plan or gives the same reason`, async () => {
  for (const [i, p] of all.entries()) for (const [doc, s] of Object.entries(p.docs)) {
    const n = lex(s).toks.length, step = Math.ceil((i < 6 ? 60 : 200) / ROUNDS)
    if (kind === 'withs' || kind === 'body') check(kind, p, somewhere(p, doc, kind, 0), `project ${i}`); else for (let k = next(step); k < n; k += 1 + next(2 * step)) check(kind, p, somewhere(p, doc, kind, k), `project ${i}`)
    await breathe()
  }
})
test('damaged projects: every refactoring makes the same plan or gives the same reason', async () => {
  for (let i = 0; i < 100 * ROUNDS; i++) { const p = broken(pick([...samples, laid, laid, pick(specs)])); for (let k = 0; k < 4; k++) { const kind = pick(Object.keys(actions)), doc = pick(Object.keys(p.docs)); check(kind, p, somewhere(p, doc, kind, next(lex(p.docs[doc]).toks.length || 1)), `round ${i} of seed ${SEED}`) } if (i % 10 === 9) await breathe() }
  assert.ok(tally.made > tally.plans / 20, `${tally.made} of ${tally.plans} plans changed something`)
})
test('quick fixes: same offers, same plans', async () => {
  let n = 0
  for (let i = 0; i < 25 * ROUNDS; i++) {
    const p = i < 6 ? all[i] : broken(pick([...samples, laid]))
    for (const r of fixes(p, library)) { n++; const d = difference(r.was, r.now), why = d && corrected('fix', Object.values(p.docs).join('\n;\n'), r); if (d && !why) assert.fail(`round ${i} of seed ${SEED}: ${r.of}\n${d}\n${JSON.stringify(p.docs)}`) }
    await breathe()
  }
  assert.ok(n > 300, `${n} offers`)
})

// The listed corrections, each with what the reference does.
const at = (p, doc, needle, offset = 0) => { const i = p.docs[doc].indexOf(needle); assert.ok(i >= 0, needle); return i + offset }
const text = (plan, doc = 'main#body') => { assert.equal(plan.error, undefined); return plan.next.docs[doc] }
test('correction: a name in comments ends where a word ends, in any script, and new names may have any letters', () => {
  const p = main('--  Größe and Größen: Größe\r\nprocedure Main is\r\n   Größe : Integer := 1;  --  die Größe\r\nbegin\r\n   Größe := Größe + 1;\r\nend Main;\r\n'), args = [p, library, 'main#body', at(p, 'main#body', 'Größe :'), 'Länge', { comments: true }], plan = R.rename(...args)
  assert.equal(text(plan), '--  Länge and Größen: Länge\nprocedure Main is\n   Länge : Integer := 1;  --  die Länge\nbegin\n   Länge := Länge + 1;\nend Main;\n'); assert.equal(plan.inComments, 3)
  assert.match(OldRefactor.rename(...args).error, /not an Ada identifier/)
  const q = main('procedure Main is\n   --  Set and Setä, Set_Up\n   procedure Set is null;\nbegin\n   Set;\nend Main;\n'), rest = [q, library, 'main#body', at(q, 'main#body', 'Set is'), 'Put', { comments: true }]
  assert.match(text(R.rename(...rest)), /--  Put and Setä, Set_Up/); assert.match(text(OldRefactor.rename(...rest)), /Putä/)
  const t = main('with Tool; procedure Main is begin Tool.Go; end Main;', { 'tool#spec': 'package Tool is\n   procedure Go is null;\nend Tool;\n' })
  assert.match(R.rename(t, library, 'tool#spec', at(t, 'tool#spec', 'Tool'), 'Größe').error, /cannot be the name of a package: files are named after it/)
})
test('names and positions beyond ASCII, with carriage returns, in every refactoring', () => {
  const p = main('with Werk;\r\nprocedure Main is\r\n   --  😀 Zähler\r\n   Zähler : Integer := 0;  Text : String := "😀ä";\r\nbegin\r\n   Zähler := 4711;  --  😀\r\n   Werk.Öffne (Zähler, 4711);\r\nend Main;\r\n', { 'werk#spec': 'package Werk is\r\n   --  Öffnet 😀.\r\n   procedure Öffne (Größe, Zahl : Integer) is null;\r\nend Werk;\r\n' })
  assert.deepEqual([...R.fullAnalysis(p, library).problems.values()].flat().map(x => x.msg), ['"Text" is never used'])
  const o = R.occurrences(R.fullAnalysis(p, library), R.symbolsAt(R.fullAnalysis(p, library), 'werk#spec', at(p, 'werk#spec', 'Öffne ('))).list; assert.deepEqual(o.map(x => p.docs[x.doc].slice(x.from, x.to)), ['Öffne', 'Öffne'])
  assert.match(text(R.toggleNamed(p, library, 'main#body', at(p, 'main#body', 'Öffne'))), /Werk\.Öffne\s*\(Größe => Zähler,\s*Zahl\s*=> 4711\)/)
  assert.match(text(R.extractConstant(p, library, 'main#body', at(p, 'main#body', '4711'), at(p, 'main#body', '4711'), 'Köln')), /Köln\s*: constant := 4711;[^]*Zähler := Köln;  --  😀[^]*\(Zähler, Köln\)/)
  const from = at(p, 'main#body', 'Zähler := 4711'), e = R.extractProcedure(p, library, 'main#body', from, from + 'Zähler := 4711;'.length, 'Lösche'); assert.match(text(e), /procedure Lösche \(Zähler : out Integer\) is[^]*Zähler := 4711;  --  😀[^]*begin\n   Lösche \(Zähler\);/)
  const m = R.moveSubprogram(p, library, 'werk#spec', at(p, 'werk#spec', 'Öffne ('), 'Neu'); assert.match(text(m), /Neu\.Öffne \(Zähler, 4711\)/); assert.match(m.next.docs['neu#spec'], /--  Öffnet 😀\.\n   procedure Öffne/)
})
test('correction: statements leave a procedure whose begin is not alone on its line', () => {
  const p = main('procedure Main is X : Integer := 1; begin X := 2; X := 3; end Main;'), args = [p, library, 'main#body', at(p, 'main#body', 'X := 2'), at(p, 'main#body', 'X := 2', 7), 'Go']
  assert.match(text(R.extractProcedure(...args)), /is\n   X : Integer := 1;\n\n   procedure Go \(X : out Integer\) is[^]*begin\n   Go \(X\);\n   X := 3;/); assert.match(OldRefactor.extractProcedure(...args).error, /This would break/)
})
test('correction: comments between with clauses and arguments stay', () => {
  const p = main('with Tool;\r\nwith --  why\r\n  Tool.Sub;\r\nwith Ada.Text_IO;\r\nprocedure Main is\r\nbegin\r\n   Tool.Go;\r\n   Tool.Sub.Go;\r\nend Main;\r\n', { 'tool#spec': 'package Tool is\r\n   procedure Go is null;\r\nend Tool;\r\n', 'tool.sub#spec': 'package Tool.Sub is\r\n   procedure Go is null;\r\nend Tool.Sub;\r\n' })
  assert.match(text(R.organizeWiths(p, library, Project.analyse(p, library), 'main#body')), /^with Tool;\nwith\s+--  why\n\s*Tool\.Sub;\nprocedure/); assert.doesNotMatch(text(OldRefactor.organizeWiths(p, library, OldProject.analyse(p, library), 'main#body')), /why/)
  const q = main('procedure Main is\n   procedure P (A, B : Integer) is null;\nbegin\n   P (A --  first\n      => 1, B => 2);\nend Main;\n'), args = [q, library, 'main#body', at(q, 'main#body', 'P (A --')]
  assert.match(text(R.toggleNamed(...args)), /--  first/); assert.doesNotMatch(text(OldRefactor.toggleNamed(...args)), /--  first/)
})
test('correction: lines that end with a carriage return and a line feed go as a whole', () => {
  const p = main('procedure Main is begin null; end Main;', { 'tool#spec': 'package Tool is\r\n   --  Goes.\r\n   procedure Go;\r\n   procedure Stay;\r\nend Tool;\r\n', 'tool#body': 'package body Tool is\r\n   procedure Go is\r\n   begin\r\n      null;\r\n   end Go;\r\n\r\n   procedure Stay is null;\r\nend Tool;\r\n' })
  const args = [p, library, 'tool#spec', at(p, 'tool#spec', 'Go;'), 'Other'], was = OldRefactor.moveSubprogram(...args), now = R.moveSubprogram(...args)
  assert.equal(text(now, 'tool#spec'), 'package Tool is\n   procedure Stay;\nend Tool;\n'); assert.equal(text(was, 'tool#spec'), 'package Tool is\n\n   procedure Stay;\nend Tool;\n')
})
test('correction: an imported subprogram gets no body, and a body that is no package gets nothing', () => {
  const p = main('procedure Main is begin null; end Main;', { 'tool#spec': 'package Tool is\n   procedure Go;\n   procedure Outside with Import, Convention => C;\nend Tool;\n' })
  assert.doesNotMatch(text(R.createBody(p, library, 'tool#spec'), 'tool#body'), /Outside/); assert.match(text(OldRefactor.createBody(p, library, 'tool#spec'), 'tool#body'), /Outside/)
  const q = { ...p, docs: { ...p.docs, 'tool#body': 'procedure Odd is begin null; end Odd;\n' } }; assert.equal(R.createBody(q, library, 'tool#spec').error, 'The body of Tool holds no package.')
  const r = main('procedure Main is begin null; end Main;', { 'a#spec': 'package A is\n   procedure Go is null;\nend A;\n', 'b#spec': 'package B is\nend B;\n', 'b#body': 'procedure Odd is begin null; end Odd;\n' }); assert.equal(R.moveSubprogram(r, library, 'a#spec', at(r, 'a#spec', 'Go'), 'B').error, 'B is not a package.')
})
test('a change that empties the beginning of a text', () => {
  const p = main('with Ada.Streams;\n\nprocedure Main is\nbegin\n   null;\nend Main;\n'), an = Project.analyse(p, library), x = an.problems.get('main#body').find(x => x.code === 'unused-with')
  assert.equal(text(R.quickFixes(p, library, an, x)[0].run()), 'procedure Main is\nbegin\n   null;\nend Main;\n')
  const q = { ...p, docs: { 'main#body': '\n\n' + p.docs['main#body'] } }, b = Project.analyse(q, library); assert.equal(R.quickFixes(q, library, b, b.problems.get('main#body')[0])[0].run().error, undefined)
})
test('correction: a refactoring that cannot be checked says why', () => {
  const p = main('procedure Main is begin null; end Main;'); assert.equal(R.rename(p, library, 'gone#spec', 0, 'X').error, 'This text is not part of the project.')
  for (const f of [() => R.rename({ ...p, targets: [] }, library, 'main#body', 10, 'Go'), () => R.toggleNamed({ ...p, targets: [] }, library, 'main#body', 10)]) assert.equal(f().error, 'Select a target first.')
  const q = main('procedure Main is\nbegin\n   Lost;\nend Main;\n'), an = Project.analyse(q, library), [offer] = R.quickFixes(q, library, an, an.problems.get('main#body')[0])
  assert.equal(offer.run().error, undefined); const other = { ...q, docs: { 'main#body': q.docs['main#body'] + '--  more' } }
  assert.equal(R.quickFixes(other, library, an, an.problems.get('main#body')[0])[0].run().error, 'The text has changed since.')
  assert.match(R.rename(main('with Tool; procedure Main is begin null; end Main;', { 'tool#spec': 'package Tool is end Tool;', 'other#spec': '' }), library, 'tool#spec', 8, 'Other').error, /already exists/)
})
test('a problem that the analysis did not find has no quick fix', () => {
  const p = main('procedure Main is\nbegin\n   Lost;\nend Main;\n'), an = Project.analyse(p, library), [x] = an.problems.get('main#body')
  assert.ok(R.quickFixes(p, library, an, { ...x, everywhere: true }).length)
  for (const other of [{ code: 'compiler', msg: 'missing ";"' }, { doc: 'gone#spec' }, { from: 1 }]) assert.deepEqual(R.quickFixes(p, library, an, { ...x, ...other }), [])
  const own = { severity: 'error', code: 'undefined', msg: 'made up', from: 0, to: 1, doc: 'main#body', targets: ['pico'] }; an.problems.get('main#body').push(own); assert.deepEqual(R.quickFixes(p, library, an, own), [])
})
test('an offer can still be chosen after a new analysis has replaced its own', async () => {
  v8.setFlagsFromString('--expose-gc'); const gc = vm.runInNewContext('gc'), rest = () => new Promise(r => setTimeout(r, 10))
  const p = main('procedure Main is\nbegin\n   Lost;\nend Main;\n'), offers = (() => { const an = Project.analyse(p, library); return R.quickFixes(p, library, an, an.problems.get('main#body')[0]) })()
  for (let i = 0; i < 4; i++) { Project.analyse(main(`procedure Main is\nbegin\n   Other_${i};\nend Main;\n`), library); await rest(); gc(); await rest() }
  assert.match(text(offers[0].run()), /procedure Lost is/)
})
test('a text longer than the stack of the module can be changed, and in very many places', () => {
  const rows = Array.from({ length: 40000 }, (_, i) => `   Value_Number_${i} : Integer := Start;\n`).join(''), p = main('procedure Main is begin null; end Main;', { 'long#spec': `package Long is\n   Start : constant := 1;\n${rows}end Long;\n` })
  assert.ok(p.docs['long#spec'].length > 1.5 * 2 ** 20); const plan = R.rename(p, library, 'long#spec', at(p, 'long#spec', 'Start'), 'First'); assert.equal(plan.error, undefined); assert.equal(plan.count, 40001)
  const q = main(`procedure Main is\n   X : Integer := 1;\nbegin\n${'   X := X + 1;\n'.repeat(140000)}end Main;\n`); assert.equal(R.rename(q, library, 'main#body', at(q, 'main#body', 'X'), 'Y').count, 280001)
})
test('the package list asks once for the declarations of a text, not for each', () => {
  const p = project('climate_station'), an = Project.analyse(p, library), real = language.exchange; let calls = 0; language.exchange = function (...a) { calls++; return real.apply(this, a) }
  try { for (const u of an.units.values()) for (const s of u.symbols) Model.signature(s) } finally { delete language.exchange }
  assert.ok(calls <= an.units.size, `${calls} calls for ${an.units.size} texts`)
})
test('a renamed package says which documents have new names', () => {
  const p = project('climate_station'), { rename } = R.rename(p, library, 'climate#spec', at(p, 'climate#spec', 'package Climate', 9), 'Weather')
  assert.deepEqual([...rename].sort(), [['climate#body', 'weather#body'], ['climate#spec', 'weather#spec'], ['climate.alarm#body', 'weather.alarm#body'], ['climate.alarm#spec', 'weather.alarm#spec']])
})
test('a preview carries the analysis after the change', () => {
  const p = project('climate_station'), plan = R.rename(p, library, 'signals#body', at(p, 'signals#body', 'Blink'), 'Flash')
  assert.ok(Object.keys(plan).includes('after')); assert.equal(plan.after, plan.after); assert.deepEqual([...plan.after.problems.values()].flat(), []); assert.equal(difference(fullAnalysis(plan.next, library).units.size, plan.after.units.size), null)
  assert.ok(R.symbolsAt(plan.after, 'signals#spec', plan.next.docs['signals#spec'].indexOf('Flash')).length)
})
test('a letter sends the text it is in, and no other', () => {
  const long = `package Long is\n${Array.from({ length: 3000 }, (_, i) => `   X${i} : Integer := ${i};\n`).join('')}end Long;\n`, p = main('with Long; procedure Main is begin Long.X1 := 2; end Main;', { 'long#spec': long }); Project.analyse(p, library)
  const real = language.exchange; let sent = 0; language.exchange = function (name, args, data) { sent += (JSON.stringify(args) || '').length + (data?.length || 0); return real.call(this, name, args, data) }
  try { const a = Project.analyse({ ...p, docs: { ...p.docs, 'main#body': p.docs['main#body'] + ' ' } }, library); assert.equal(a.problems.get('main#body')?.length ?? 0, 0) } finally { delete language.exchange }
  assert.ok(sent > 0 && sent < 1000, `${sent} bytes`)
})
