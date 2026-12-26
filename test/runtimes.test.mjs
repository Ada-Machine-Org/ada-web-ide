// SPDX-License-Identifier: AGPL-3.0-or-later
// The descriptions of the runtimes: data/runtimes.json against the runtimes in compiler/, and what the IDE makes of it.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { project, library } from './helpers.mjs'
import { describeShipped, kits, dataFile } from '../tools/build-runtimes.mjs'
import { PROGRAMS } from '../tools/runtime-programs.mjs'
import * as R from '../src/platform/runtimes.js'
import { PROFILES, TARGETS } from '../src/platform/targets.js'
import { kitFor, messages } from '../src/compiler/driver.js'
import { place, program } from '../src/platform/program.js'

const facts = JSON.parse(fs.readFileSync(dataFile)), ids = R.STATEMENTS.map(s => s.id)
// Compiles all programs of tools/runtime-programs.mjs with every runtime. If this fails: node tools/build-runtimes.mjs, then read the changes.
test('data/runtimes.json is what the shipped runtimes hold and what the compiler accepts and refuses', async t => {
  assert.deepEqual(Object.keys(facts), kits)
  for (const k of kits) await t.test(k, async () => assert.deepEqual(await describeShipped(k), facts[k]))
})
test('every statement has its programs and its words', () => {
  assert.deepEqual(ids, Object.keys(PROGRAMS))
  for (const [k, f] of Object.entries(facts)) for (const s of R.STATEMENTS) { assert.equal(typeof R.words(s, f), 'string', `${k} ${s.id}`); if (!R.works(f, s.id)) assert.ok(Array.isArray(f.works[s.id].why)) }
  assert.deepEqual(PROFILES.map(p => p.id), Object.keys(R.PURPOSE))
})
test('the known limits of each runtime', () => {
  const no = k => ids.filter(id => !R.works(facts[k], id)), tasks = ['tasks', 'protected', 'delay', 'clock', 'interrupts'], never = ['rendezvous', 'dynamic', 'propagation', 'finalization', 'containers']
  assert.deepEqual(no('pico-tasking').sort(), [...never].sort()); assert.deepEqual(no('pico').sort(), [...tasks, ...never].sort()); assert.deepEqual(no('esp32c3').sort(), no('pico').sort())
  assert.deepEqual(no('uno').sort(), [...tasks, ...never, 'checks', 'image', 'maths', 'strings', 'text', 'wide'].sort())
  assert.match(R.failure(facts.pico), /debug probe and restarts/); assert.match(R.failure(facts.esp32c3), /UART0 and stops/); assert.match(R.failure(facts.uno), /sleeps.*A value outside its range does not lead here/); assert.match(R.takes(facts['pico-tasking']).join(), /125 MHz.*TIMER_IRQ_3.*one core/)
  assert.deepEqual(R.reasons(facts.uno, 'text'), { restrictions: ['No_IO'], missing: [] }); assert.deepEqual(R.reasons(facts.pico, 'protected'), { restrictions: [], missing: [] })
})
test('crates and versions are those the targets name', () => {
  for (const t of TARGETS) for (const [p, crate] of Object.entries(t.runtimes)) { const k = kitFor(t.id, p); if (k) assert.ok((t.bare || crate).startsWith(facts[k].crate), `${t.id} ${p}`); if (k && t.id === 'pico') assert.equal(crate, `${facts[k].crate} ${facts[k].version}`) }
})
test('nothing is said about runtimes that are not here', () => {
  for (const t of ['pico', 'uno', 'esp32c3']) assert.equal(R.on(facts, t, 'embedded').facts, null)
  assert.equal(R.on(facts, 'pico', 'embedded').state, 'simulated'); assert.equal(R.on(facts, 'esp32c3', 'light-tasking').state, 'simulated'); assert.equal(R.on(facts, 'uno', 'light-tasking').state, 'none'); assert.equal(R.on(facts, 'esp32c3', 'light').state, 'built')
  assert.deepEqual(R.described(facts, ['pico'], 'embedded').list, []); const d = R.described(facts, ['uno'], 'light-tasking'); assert.equal(d.other, true); assert.equal(d.list[0].t.id, 'pico')
  assert.deepEqual(R.compare(facts, ['pico', 'esp32c3'], 'light', 'embedded'), [])
})
test('a comparison names what is gained and lost, and the packages that need more', () => {
  const [c, ...rest] = R.compare(facts, ['pico', 'uno', 'esp32c3'], 'light', 'light-tasking'); assert.equal(rest.length, 0); assert.deepEqual(c.gains, ['tasks', 'protected', 'delay', 'clock', 'interrupts']); assert.deepEqual(c.loses, []); assert.ok(c.packs.gains.includes('Ada.Real_Time')); assert.deepEqual(c.packs.loses, [])
  assert.deepEqual(R.compare(facts, ['pico'], 'light-tasking', 'light')[0].loses, c.gains)
  const p = project('two_tasks', ['pico'], 'light-tasking'), low = R.beyond(p, library, 'light'); assert.ok(low.size > 0 && [...low.values()].some(s => s.has('tasks'))); assert.equal(R.beyond(p, library, 'light-tasking').size, 0); for (const s of low.values()) for (const id of s) assert.ok(ids.includes(id), id)
  assert.deepEqual([...R.needs(p, library, 'light-tasking', 'light').lost], [...low]); assert.deepEqual([...R.needs({ ...p, profile: 'light' }, library, 'light', 'light-tasking').needed], [...low])
  assert.equal(R.higher(facts, ['pico'], 'light', 'tasks'), 'light-tasking'); assert.equal(R.higher(facts, ['uno'], 'light', 'tasks'), null); assert.equal(R.higher(facts, ['pico'], 'light', 'finalization'), null)
})
test('what a switch means for the packages is said for each construct', () => {
  const of = (text, from, to) => { const p = project('blink', ['pico'], from), n = R.needs({ ...p, docs: { ...p.docs, 'main#body': text } }, library, from, to), l = m => [...m].flatMap(([n, ids]) => [...ids].map(i => `${n} ${i}`)); return [l(n.needed), l(n.lost), l(n.lacking), n.instead, n.unread] }
  const both = 'with Ada.Finalization;\nprocedure Main is\n   X : Ada.Finalization.Controlled;\nbegin\n   delay 0.5;\nend Main;\n', waits = 'procedure Main is\nbegin\n   delay 0.5;\nend Main;\n'
  assert.deepEqual(of(both, 'light', 'light-tasking'), [['main delay'], [], ['main finalization'], null, []])
  assert.deepEqual(of(both, 'light-tasking', 'light'), [[], ['main delay'], ['main finalization'], null, []])
  assert.deepEqual(of(both, 'light', 'embedded'), [['main finalization'], [], [], null, []])
  assert.deepEqual(of(waits, 'light', 'embedded'), [[], [], [], 'light-tasking', []])                    // it needs more than light, but not embedded
  assert.deepEqual(of(waits + 'begin (;', 'light-tasking', 'light'), [[], [], [], null, ['main']])       // nothing is known about it
})
test('a problem leads to the statement behind it', () => {
  const p = project('blink', ['pico', 'uno', 'esp32c3']), prog = program(p, 'pico'), of = (text, t = 'pico', profile = 'light') => R.behind(facts, { ...p, profile }, place(prog, messages(`main.adb:3:1: ${text}\n`)[0], t))
  assert.deepEqual(of('error: violation of implicit restriction "No_Tasking"\nmain.adb:3:1: error: file s-taskin.ads not found'), { runtime: 'light', id: 'tasks' })
  assert.deepEqual(of('error: construct not allowed in configurable run-time mode\nmain.adb:3:1: error: file s-tpoben.ads not found'), { runtime: 'light', id: 'protected' })
  assert.deepEqual(of('error: construct not allowed in configurable run-time mode\nmain.adb:3:1: error: file s-taprob.ads not found'), { runtime: 'light', id: 'protected' }); assert.deepEqual(of('error: file s-valflt.ads not found', 'uno'), { runtime: 'light', id: 'image' })
  assert.deepEqual(of('error: violation of restriction "No_Io" at /rts/gnat.adc:243', 'uno'), { runtime: 'light', id: 'text' })
  assert.deepEqual(of('error: "Ada.Streams" is not a predefined library unit'), { runtime: 'light', id: 'packages' }); assert.deepEqual(of('error: violation of restriction "No_Requeue_Statements"', 'pico', 'light-tasking'), { runtime: 'light-tasking', id: 'restrictions' })
  assert.deepEqual(of('warning: pragma Restrictions (No_Exception_Propagation) in effect, this handler can never be entered, and has been removed'), { runtime: 'light', id: 'propagation' })
  assert.deepEqual(of('error: "Ada.Finalization" is not a predefined library unit', 'esp32c3', 'light-tasking'), { runtime: 'light', id: 'finalization' })
  assert.equal(of('error: violation of restriction "No_Recursion" at main.adb:1'), null); assert.equal(of('error: missing ";"'), null)
  assert.deepEqual(R.behind(facts, p, { code: 'runtime', about: 'delay', targets: ['uno'] }), { runtime: 'light', id: 'delay' })
})
