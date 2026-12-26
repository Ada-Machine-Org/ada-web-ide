// SPDX-License-Identifier: AGPL-3.0-or-later
// Costs of subprograms: the real compiler builds the programs in test/costs, the Ada module reads the result.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project, analyse, library as data } from './helpers.mjs'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { build, kitFor } from '../src/compiler/driver.js'
import { stackFrames } from '../src/compiler/image.js'
import { unpack } from '../src/compiler/tools.js'
import { program } from '../src/platform/program.js'
import { measure, keys } from '../src/platform/costs.js'
import { load } from '../src/core/ada.js'

const dir = fileURLToPath(new URL('../compiler', import.meta.url)), kits = {}, source = f => fs.readFileSync(new URL('costs/' + f, import.meta.url), 'utf8')
const kit = k => kits[k] ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map), 2) } })()
after(async () => { for (const k of Object.values(kits)) (await k).close() })
function figures(tid, profile = 'light') {
  const p = project('blink', [tid], profile); Object.assign(p.docs, { 'figures#spec': source('figures.ads'), 'figures#body': source('figures.adb'), 'figures.child#spec': source('figures-child.ads'), 'figures.child#body': source('figures-child.adb'), 'main#body': source('main.adb') })
  if (profile !== 'light') { p.docs['turns#spec'] = source('turns.ads'); p.docs['turns#body'] = source('turns.adb'); p.docs['main#body'] = p.docs['main#body'].replace('with Figures.Child;', 'with Figures.Child;\nwith Turns;').replace('   loop', '   loop\n      Turns.Guard.Set (Sink);') }
  return p
}
const plain = exec => (t, a, ...x) => exec(t, a.filter(s => s !== '-g'), ...x)
async function costs(p, tid, exec = x => x) {
  const name = kitFor(tid, p.profile), k = await kit(name), prog = program(p, tid), r = await build({ kit: name, ...prog, library: k.library, exec: exec(k.exec) }), w = analyse(p, data).worlds.get(tid)
  const m = await measure(r.elf, w, prog), find = key => { const l = [...m.of].filter(([x]) => x.startsWith(key)); assert.equal(l.length, 1, `${key}: ${l.map(x => x[0])}`); return l[0][1] }
  return { r, w, ...m, find, one: key => { const x = find(key); assert.equal(x.own.length, 1, key); return x.own[0] } }
}

for (const tid of ['pico', 'uno']) test(`figures of overloads, nested ones, instances and recursion, ${tid}`, async () => {
  const c = await costs(figures(tid), tid), { one, find } = c, lead = tid === 'uno' ? 2 : 0
  // Overloads: each name in the image belongs to the declaration with these parameters
  assert.deepEqual(['figures.add (integer)', 'figures.add (count)', 'figures.add (integer; integer)', 'figures.add (integer) integer'].map(k => c.of.get(k).own[0].name), ['figures__add', 'figures__add__2', 'figures__add__3', 'figures__add__4'])
  assert.ok(find('figures.child.add (').inlined); assert.equal(find('figures.child.add (').own.length, 0); assert.deepEqual(find('figures.child.add (').into.map(s => s.name), ['_ada_main'])
  assert.equal(one('figures.outer.inner.innermost').name, 'figures__outer__inner__innermost'); assert.equal(one('figures.outer.inner (boolean)').name, 'figures__outer__B_2__inner')
  assert.ok(find('figures."+"').inlined); assert.ok(find('figures.small').inlined)
  assert.deepEqual({ ...find('figures.never_called') }, { own: [], inlined: false, into: [] })
  assert.deepEqual(find('figures.counters.bump').own.map(s => s.title), ['Figures.Child.By_Two.Bump', 'Figures.Child.By_Three.Bump'])
  assert.equal(one('figures.child.exchange').name, 'figures__child__exchange'); assert.equal(one('figures.swap').name, 'figures__child__exchange')
  assert.equal(one('main').name, '_ada_main')
  // Stack
  assert.ok(one('figures.large').stack >= 200 * (tid === 'uno' ? 2 : 4)); assert.equal(one('figures.large').total, one('figures.large').stack + (tid === 'uno' ? 2 : 0)); assert.equal(one('figures.large').atLeast, false)
  assert.equal(one('figures.again').total, null); assert.deepEqual(one('figures.again').why.map(x => x.what), ['recursion']); assert.equal(one('figures.odd').total, null); assert.equal(one('main').total, null)
  assert.ok(one('figures.sized').dynamic); assert.ok(one('figures.sized').atLeast); assert.deepEqual(one('figures.sized').why.map(x => x.what), ['data'])
  for (const k of ['figures.through', 'figures.any']) { assert.ok(one(k).atLeast, k); assert.deepEqual(one(k).why.map(x => [x.what, c.all[x.at].name]), [['calls', k.replace('.', '__')]]) }
  const add = c.all.find(s => s.name === 'figures__add__3'), called = c.all.find(s => s.name === 'figures__add'); assert.ok(add.calls.includes(c.all.indexOf(called))); assert.ok(add.total > add.stack)
  if (tid === 'pico') assert.ok(called.failing.total > called.total, 'a check that fails calls the last chance handler'); else assert.equal(called.failing, undefined, 'the Uno has no checks')
  // What LLVM notes about frames has to agree
  const by = new Map(c.all.map(s => [s.name, s])); let n = 0; for (const f of stackFrames(c.r.elf)) if (by.has(f.name)) { n++; assert.equal(by.get(f.name).stack - lead, f.size, f.name) } assert.ok(n > 15)
})
test('tasks and protected operations', async () => {
  const p = figures('pico', 'light-tasking'), c = await costs(p, 'pico')
  assert.equal(c.one('turns.worker').name, 'turns__workerTKB'); assert.ok(c.find('turns.guard.set').inlined); assert.match(c.one('turns.guard.wait').name, /^turns__guard__wait_E/)
})
test('the image is the same with and without the lines in the ELF file', async () => {
  for (const tid of ['pico', 'uno']) { const p = figures(tid), a = await costs(p, tid), b = await costs(p, tid, plain); assert.deepEqual(a.r.image, b.r.image); assert.deepEqual(a.all, b.all); assert.ok([...b.of.values()].every(x => !x.inlined)) }
})
test('every subprogram of the samples has figures or a reason', async () => {
  for (const [name, tid, profile] of [['climate_station', 'pico'], ['climate_station', 'uno'], ['two_tasks', 'pico', 'light-tasking']]) {
    const c = await costs(project(name, [tid], profile), tid); assert.ok([...c.of.values()].filter(x => x.own.length || x.inlined).length > 3, name)
    const main = c.one('main'); assert.ok(main.total > main.stack && main.instructions > 20 && main.size >= 2 * main.instructions)
  }
})
test('a key survives edits elsewhere', () => {
  const p = figures('uno'), of = () => [...keys(analyse(p, data).worlds.get('uno')).values()].filter(k => k.startsWith('figures.add')), a = of(); assert.equal(a.length, 4)
  p.docs['figures#body'] = p.docs['figures#body'].replace('Sink := N;', 'Sink := N + 1; Sink := N;'); assert.deepEqual(of(), a)
})
/** An ELF file for Thumb with one subprogram, "made", of these instructions. */
function thumb(...code) {
  const b = new DataView(new ArrayBuffer(300)), names = '\0made\0', part = (i, category, flags, offset, size, link) => [0, category, flags, 0, offset, size, link].forEach((x, k) => b.setUint32(100 + 40 * i + 4 * k, x, true))
  b.setUint32(0, 0x464c457f, true); b.setUint8(4, 1); b.setUint8(5, 1); b.setUint16(18, 40, true); b.setUint32(32, 100, true); b.setUint16(46, 40, true); b.setUint16(48, 4, true); code.forEach((x, i) => b.setUint16(52 + 2 * i, x, true))
  part(1, 1, 4, 52, 2 * code.length, 0); part(2, 2, 0, 260, 32, 3); part(3, 3, 0, 292, names.length, 0); [...names].forEach((c, i) => b.setUint8(292 + i, c.charCodeAt(0)))
  b.setUint32(276, 1, true); b.setUint32(280, 1, true); b.setUint32(284, 2 * code.length, true); b.setUint8(288, 0x12); b.setUint16(290, 1, true); return new Uint8Array(b.buffer)
}
test('arithmetic with the smallest integer does not stop the analysis', async () => {
  const m = await load('costs'), made = (...code) => m.exchange('analyse', { declared: [] }, thumb(...code)).value.subprograms[0]
  // movs r0, #1; lsls r0, r0, #31 and then: negs r0, r0 | subs r1, r1, r0 with r1 = 0 | add sp, r0; push {r4}
  const usual = made(0xb510, 0xbd10); assert.equal(usual.stack, 8); assert.equal(usual.dynamic, false)
  for (const rest of [[0x4240], [0x2100, 0x1a09]]) { const s = made(0x2001, 0x07c0, ...rest, 0x4770); assert.equal(s.stack, 0); assert.equal(s.dynamic, false) }
  for (const to of [[], [0x3801]]) { const s = made(0x2001, 0x07c0, ...to, 0x4485, 0xb410, 0x4770); assert.equal(s.stack, 4); assert.equal(s.dynamic, true, 'no such stack exists') }
})
test('what is not a program for these processors is refused', async () => {
  const m = await load('costs'); assert.throws(() => m.exchange('analyse', {}, new Uint8Array(100)), /not a 32-bit little-endian ELF file/); assert.throws(() => m.exchange('analyse', {}, new Uint8Array(0)), /ELF/)
})
