// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import { project, problems, at, library, analyse, fullAnalysis } from './helpers.mjs'
import * as R from '../src/ada/refactor.js'
import { docOf } from '../src/ada/model.js'
import { lex } from '../src/ada/syntax.js'

const clean = plan => { assert.equal(plan.error, undefined); assert.deepEqual(problems(plan.next).map(p => p.doc + ': ' + p.msg), []); return plan.next }

test('rename follows a subprogram through spec, body, callers and named arguments', () => {
  const p = project('climate_station')
  const n = clean(R.rename(p, library, 'signals#body', at(p, 'signals#body', 'Blink'), 'Flash'))
  assert.match(n.docs['main#body'], /Signals\.Flash \(Times => 5\)/); assert.match(n.docs['signals#spec'], /procedure Flash/); assert.match(n.docs['signals#body'], /end Flash;/)
  const q = clean(R.rename(p, library, 'signals#spec', at(p, 'signals#spec', 'Times'), 'Pulses'))
  assert.match(q.docs['main#body'], /Blink \(Pulses => 5\)/); assert.match(q.docs['signals#body'], /1 \.\. Pulses loop/)
})
test('renaming a Board member changes every variant, selected or not', () => {
  const p = project('climate_station', ['pico'])
  const n = R.rename(p, library, 'main#body', at(p, 'main#body', 'Setup'), 'Bring_Up').next
  for (const b of ['pico', 'uno', 'esp32c3']) { assert.match(n.docs[`board@${b}#spec`], /procedure Bring_Up;/); assert.match(n.docs[`board@${b}#body`], /end Bring_Up;/) }
})
test('renaming a package renames its children and context clauses', () => {
  const p = project('climate_station')
  const n = clean(R.rename(p, library, 'climate#spec', at(p, 'climate#spec', 'package Climate', 9), 'Weather'))
  assert.ok(n.docs['weather.alarm#body'] && !n.docs['climate#spec']); assert.match(n.docs['main#body'], /with Weather\.Alarm;/); assert.match(n.docs['weather.alarm#spec'], /end Weather\.Alarm;/)
})
test('rename refuses capture, reserved words, crates and other main names', () => {
  const p = project('climate_station')
  assert.match(R.rename(p, library, 'climate#body', at(p, 'climate#body', 'Primed'), 'Next').error, /already means|break/)
  assert.match(R.rename(p, library, 'climate#body', at(p, 'climate#body', 'Primed'), 'loop').error, /reserved/)
  assert.match(R.rename(p, library, 'signals#body', at(p, 'signals#body', 'Delay_Ms'), 'Wait').error, /read-only/)
  assert.match(R.rename(p, library, 'main#body', at(p, 'main#body', 'procedure Main', 11), 'Start').error, /Main or Climate_Station/)
  assert.ok(R.rename(p, library, 'main#body', at(p, 'main#body', 'procedure Main', 11), 'Climate_Station').next.docs['climate_station#body'])
})
test('rename reaches labels, parameters of accept statements, handlers and units in use clauses', () => {
  const to = (src, needle, offset, name, docs = {}) => clean(R.rename({ name: 'Main', docs: { 'main#body': src, ...docs }, targets: ['pico'], profile: 'embedded', crates: [] }, library, 'main#body', src.indexOf(needle) + offset, name)).docs
  const label = 'procedure Main is begin goto L; <<L>> null; end Main;'
  for (const [needle, offset] of [['goto L', 5], ['<<L', 2]]) assert.match(to(label, needle, offset, 'Done')['main#body'], /goto Done;\s+<<Done>>/)
  const task = 'procedure Main is X : Integer := 0; task T is entry S (A : Integer); entry F (1 .. 3) (B : Integer); end T; task body T is begin accept S (A : Integer) do X := A; end S; accept F (2) (B : Integer) do X := B; end F; end T; begin T.S (A => X); T.F (2) (B => 3); end Main;'
  for (const [needle, offset] of [[':= A', 3], ['entry S (A', 9], ['T.S (A', 5]]) assert.equal(to(task, needle, offset, 'Value')['main#body'].match(/\bValue\b/g).length, 4)
  assert.equal(to(task, ':= B', 3, 'Value')['main#body'].match(/\bValue\b/g).length, 4)
  const handler = 'procedure Main is begin null; exception when E : others => declare Limit : Integer := 3; begin if 1 < Limit then raise; end if; exception when F : others => Limit := 4; end; end Main;'
  assert.equal(to(handler, 'Limit := 4', 0, 'Top')['main#body'].match(/\bTop\b/g).length, 3)
  const n = to('with P; procedure Main is use P; use Q; begin X := 1; end Main;', 'X :=', 0, 'Y', { 'p#spec': 'package P is package Q is X : Integer; end Q; end P;' }); assert.match(n['p#spec'], /Y : Integer/); assert.match(n['main#body'], /Y := 1/)
})
test('extract procedure derives parameters and modes', () => {
  const p = project('climate_station'), d = 'climate#body', s = p.docs[d]
  const from = s.indexOf('if Primed then'), to = s.indexOf('Next := Next + 1;') + 17
  const plan = R.extractProcedure(p, library, d, from, to, 'Remember'); const n = clean(plan)
  assert.match(plan.summary, /procedure Remember \(Raw : Sensor\.Measurement\)/); assert.match(n.docs[d], /Remember \(Raw\);/)
  const m = project('climate_station'), f = m.docs['main#body'], a = f.indexOf('if Healthy then'), b = f.indexOf('Board.Delays')
  const pl = R.extractProcedure(m, library, 'main#body', a, b, 'Cycle'); clean(pl)
  assert.match(pl.summary, /Healthy : in out Boolean/); assert.match(pl.summary, /Now : in out Climate\.Reading/)
})
test('extract procedure refuses return and exit that leave the selection', () => {
  const p = project('climate_station'), d = 'climate#body', i = at(p, d, 'if not Healthy')
  assert.match(R.extractProcedure(p, library, d, i, p.docs[d].indexOf('end if;', i), 'X').error, /return/)
})
test('extract constant replaces identical literals and types expressions', () => {
  const p = project('climate_station'), i = at(p, 'main#body', '(500)', 1)
  const plan = R.extractConstant(p, library, 'main#body', i, i, 'Pause_Ms'); clean(plan); assert.match(plan.summary, /Pause_Ms : constant := 500;/)
  const s = p.docs['signals#body'], j = s.indexOf('Half)'); assert.ok(j > 0)
})
test('named association toggles both ways', () => {
  const p = project('climate_station'), d = 'main#body', i = at(p, d, 'Report (Events.Measured', 10)
  const n = clean(R.toggleNamed(p, library, d, i)); assert.match(n.docs[d], /Event => Events\.Measured/)
  const back = clean(R.toggleNamed(n, library, d, n.docs[d].indexOf('Event => Events.Measured') + 2)); assert.equal(back.docs[d], p.docs[d])
})
test('moving a subprogram takes callers and context clauses along', () => {
  const p = project('climate_station'), d = 'climate#spec'
  const plan = R.moveSubprogram(p, library, d, at(p, d, 'Centi_Degrees'), 'Units'); const n = clean(plan)
  assert.match(n.docs['main#body'], /Units\.Centi_Degrees \(Now\)/); assert.match(n.docs['units#spec'], /Climate\.Reading/); assert.doesNotMatch(n.docs['climate#spec'], /Centi_Degrees/)
  // The preview takes the kinds of names from the analysis of the result, token by token.
  for (const [id, text] of Object.entries(n.docs)) assert.deepEqual(plan.after.units.get(id).tree.toks.map(t => t.v), lex(text).toks.map(t => t.v), id)
  assert.match(R.moveSubprogram(p, library, 'climate#body', at(p, 'climate#body', 'procedure Start', 11), 'Units').error, /only the body/)
})
test('quick fixes: missing with, typo, missing body, create from call', () => {
  const p = project('climate_station'), run = (docs, code, i = 0) => { const q = { ...p, docs: { ...p.docs, ...docs } }, an = analyse(q, library), pr = [...an.problems.values()].flat().find(x => x.code === code); assert.ok(pr, code); return R.quickFixes(q, library, an, pr)[i].run() }
  clean(run({ 'main#body': p.docs['main#body'].replace('with Events;\n', '') }, 'missing-with'))
  clean(run({ 'main#body': p.docs['main#body'].replace('Signals.Blink (Times => 5)', 'Signals.Blnk (Times => 5)') }, 'no-member'))
  assert.match(run({ 'signals#spec': p.docs['signals#spec'].replace('end Signals', '   procedure Off;\nend Signals') }, 'no-body').next.docs['signals#body'], /procedure Off is/)
  const n = run({ 'main#body': p.docs['main#body'].replace('Board.Setup;', 'Board.Setup;\n   Greet (3, True);') }, 'undefined').next
  assert.match(n.docs['main#body'], /procedure Greet \(Value : Integer; Enable : Boolean\) is/)
})
test('find references marks writes', () => {
  const p = project('climate_station'), an = fullAnalysis(p, library), o = R.occurrences(an, R.symbolsAt(an, 'climate#body', at(p, 'climate#body', 'Primed')))
  assert.equal(o.list.length, 4); assert.equal(o.list.filter(x => x.write).length, 2)
})
test('a new text takes over the version of Ada', () => {
  const p = project('climate_station'), d = 'climate#spec', first = '--  SPDX-License-Identifier: Apache-2.0\npragma ada_2022;\n\n', set = (id, v) => { p.docs[id] = v + p.docs[id].replace(/^(--.*\n)?pragma Ada_\d+;\n\n/i, '') }
  set(d, first); const spec = () => clean(R.moveSubprogram(p, library, d, at(p, d, 'Centi_Degrees'), 'Units')).docs['units#spec']
  assert.match(spec(), /^pragma ada_2022;\n\nwith Climate;\n/); set(d, ''); assert.match(spec(), /^with Climate;/)
  const q = project('blink'), make = v => { q.docs['late#spec'] = v + 'package Late is\n   procedure Do_It;\nend Late;\n'; return clean(R.createBody(q, library, 'late#spec')).docs['late#body'] }
  assert.match(make('pragma Ada_2012;\n\n'), /^pragma Ada_2012;\n\npackage body Late is/)
  for (const v of ['', 'pragma Ada_Version;\n', 'pragma Pure;\n']) assert.match(make(v), /^package body Late is/)
})
test('a moved subprogram raises the version of Ada of the package that takes it', () => {
  const p = project('blink'), move = (from, to, name = 'Dst') => {
    for (const [n, v] of [['Src', from], ['Dst', to]]) { p.docs[`${n.toLowerCase()}#spec`] = `${v}package ${n} is\n   procedure In_${n};\n   procedure Rest_${n};\nend ${n};\n`; p.docs[`${n.toLowerCase()}#body`] = `${v}package body ${n} is\n   procedure In_${n} is\n   begin\n      null;\n   end In_${n};\n   procedure Rest_${n} is null;\nend ${n};\n` }
    const n = clean(R.moveSubprogram(p, library, 'src#spec', at(p, 'src#spec', 'In_Src'), name)).docs; return ['spec', 'body'].map(x => n[`${name.toLowerCase()}#${x}`].split('\n')[0]) }
  const [a, b, c] = ['pragma Ada_2012;', 'pragma Ada_2022;', 'pragma Ada_95;'].map(x => x + '\n\n'), first = x => Array(2).fill(x.trim())
  assert.deepEqual(move(b, a), first(b)); assert.deepEqual(move(a, b), first(b)); assert.deepEqual(move(a, c), first(a)); assert.deepEqual(move(a, a), first(a)); for (const l of move(b, '')) assert.doesNotMatch(l, /pragma/)
  assert.deepEqual(move('pragma Style_Checks (Off);\n' + b, a, 'Fresh'), first(b))
})
test('the comment at the top of a file is found behind the pragmas', () => {
  const doc = s => { const p = project('blink'); p.docs['main#body'] = s; return docOf(fullAnalysis(p, library).units.get('main#body').main) }, rest = 'with Board;\n\nprocedure Main is\nbegin\n   Board.Setup;\nend Main;\n'
  for (const s of ['--  What it is.\n', 'pragma Ada_2012;\n\n--  What it is.\n', '--  SPDX-License-Identifier: X\npragma Ada_2012;\n\n--  What it is.\n', '--  What it is.\npragma Ada_2012;\n\n']) assert.equal(doc(s + rest), 'What it is.', s)
  for (const n of ['blink', 'climate_station', 'two_tasks']) assert.ok(docOf(fullAnalysis(project(n), library).units.get('main#body').main), n)
})
