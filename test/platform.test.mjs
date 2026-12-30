// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { project, problems, library, analyse } from './helpers.mjs'
import { lex } from '../src/ada/syntax.js'
import { format, formatEdits, applyEdits } from '../src/ada/format.js'
import { profileLimit, clampProfile, presetCrates } from '../src/platform/targets.js'
import { importProject } from '../src/platform/project.js'

const sources = [...library.crates.flatMap(c => Object.entries(c.specs)), ...library.projects.flatMap(p => Object.entries(importProject(p)).map(([k, v]) => [p.name + '/' + k, v]))]
const words = s => { const l = lex(s); return l.toks.map(t => t.s).join(' ') }
const prose = s => { const l = lex(s), o = []; for (const t of l.toks) for (const c of [...t.lead, ...t.trail]) o.push(c.text); for (const c of l.tail) o.push(c.text); return o.join(' ').replace(/--+/g, ' ').replace(/\s+/g, ' ') }

test('layout changes white space only, at every width', () => {
  for (const [name, src] of sources) for (const w of [30, 48, 79, 120]) { const out = format(src, w); assert.equal(words(out), words(src), `${name} at ${w}`); assert.equal(prose(out), prose(src), `${name} at ${w}: comments`) }
})
test('an extension with components has one space between with and record', () => {
  const ext = t => `package P is\n   type U is new T with ${t}\nend P;\n`
  assert.equal(format(ext('record X : Integer; end record;')), ext('record\n      X : Integer;\n   end record;')); assert.equal(format(ext('null record;')), ext('null record;')); assert.equal(format(ext('private with Size => 32;')), ext('private with Size => 32;'))
  for (const w of [10, 20, 24, 30, 79]) { const out = format('package P is type Quite_Long is new Another.Name with record X : Integer; end record; end P;', w); assert.match(out, /\bwith record$/m); assert.equal(format(out, w), out) }
})
test('layout is stable, and the stored form does not depend on the window', () => {
  for (const [name, src] of sources) { const c = format(src); for (const w of [30, 48, 120]) { const v = format(c, w); assert.equal(format(v, w), v, `${name} at ${w}`); assert.equal(format(v), c, `${name} back from ${w}`) } }
})
test('layout waits while the text does not parse, and leaves the gap at the cursor alone', () => {
  assert.equal(formatEdits('procedure Main is begin null end Main;', 79), null)
  const s = 'procedure Main is\nbegin\n   null;\n   \nend Main;\n', at = s.indexOf('\n   \n') + 4; assert.ok(applyEdits(s, formatEdits(s, 79, at)).includes('null;\n   \n'))
})
test('the runtime is what all selected targets support', () => {
  assert.equal(clampProfile('embedded', ['pico']), 'embedded'); assert.equal(clampProfile('embedded', ['pico', 'esp32c3']), 'embedded'); assert.equal(clampProfile('embedded', ['pico', 'esp32c3', 'uno']), 'light')
  assert.equal(profileLimit(['pico', 'uno']).by.id, 'uno'); assert.equal(profileLimit(['pico']).by, null)
  assert.ok(!presetCrates(['pico', 'uno'], 'light').includes('machine_tasking'))
})
test('every sample is clean on the targets its template selects', () => {
  for (const [n, t, p] of [['blink', ['pico', 'uno', 'esp32c3'], 'light'], ['blink', ['pico'], 'light-tasking'], ['climate_station', ['pico', 'uno', 'esp32c3'], 'light'], ['two_tasks', ['pico', 'esp32c3'], 'light-tasking'], ['spike1_pico', ['pico'], 'light']]) assert.deepEqual(problems(project(n, t, p)).map(x => x.doc + ': ' + x.msg), [], n)
})
test('problems name the target they occur on', () => {
  const c = project('climate_station', ['pico', 'esp32c3'], 'light-tasking'); c.docs['board@esp32c3#spec'] = c.docs['board@esp32c3#spec'].replace(/\bReport\b/g, 'Tell')
  const l = problems(c).filter(p => p.severity === 'error'); assert.ok(l.length); assert.ok(l.every(p => p.targets.join() === 'esp32c3'))
  assert.ok(problems(project('two_tasks', ['pico'], 'light')).some(p => p.code === 'runtime'))
})
test('one procedure outside packages', () => {
  const p = project('blink'); p.docs['extra#body'] = 'procedure Extra is\nbegin\n   null;\nend Extra;\n'
  assert.ok(problems(p).some(x => /only packages may be added/.test(x.msg)))
  const q = project('blink'); q.docs['main#body'] += '\nprocedure Two is\nbegin\n   null;\nend Two;\n'; assert.ok(problems(q).some(x => /one package at a time/.test(x.msg)))
  assert.ok(analyse(project('blink'), library).worlds.size === 2)
})
test('every source file names its licence', () => {
  const root = new URL('../', import.meta.url), files = ['src', 'tools', 'test'].flatMap(d => fs.readdirSync(new URL(d, root), { recursive: true }).filter(f => /\.(m?js|sh)$/.test(f)).map(f => `${d}/${f}`))
  assert.ok(files.length > 15); for (const f of [...files, 'index.html', 'privacy.html', 'styles.css']) assert.match(fs.readFileSync(new URL(f, root), 'utf8').slice(0, 120), /SPDX-License-Identifier: AGPL-3\.0-or-later/, f)
  assert.match(fs.readFileSync(new URL('LICENSE.txt', root), 'utf8'), /AFFERO GENERAL PUBLIC/); assert.match(fs.readFileSync(new URL('data/LICENSE.txt', root), 'utf8'), /Apache License[^]*LLVM Exceptions/)
})
