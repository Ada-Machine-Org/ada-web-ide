// SPDX-License-Identifier: AGPL-3.0-or-later
// The build plan in Ada against the JavaScript it replaces (test/reference): the same calls of the tools in the same order, the same images, messages and places.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project, analyse, library as data } from './helpers.mjs'
import { program as example } from './costs/programs.mjs'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { load } from '../src/core/ada.js'
import { unpack } from '../src/compiler/tools.js'
import { PROFILES } from '../src/platform/targets.js'
import * as now from '../src/compiler/driver.js'
import * as old from './reference/driver.js'
import * as image from '../src/compiler/image.js'
import * as oldImage from './reference/image.js'
import * as P from '../src/platform/program.js'
import * as oldP from './reference/program.js'
import * as R from '../src/platform/runtimes.js'
import * as oldR from './reference/runtimes.js'
import * as C from '../src/platform/costs.js'
import * as oldC from './reference/costs.js'

const dir = fileURLToPath(new URL('../compiler', import.meta.url)), kits = {}, facts = JSON.parse(fs.readFileSync(new URL('../data/runtimes.json', import.meta.url)))
const kit = k => kits[k] ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map), 2), known: new Map() } })()
after(async () => { for (const k of Object.values(kits)) (await k).close() })
let seed = 1; const random = n => { seed = (seed * 48271) % 2147483647; return seed % n }, pick = l => l[random(l.length)]
const plain = x => JSON.parse(JSON.stringify(x)), outputs = []

/** Runs the tools one after the other and notes the calls. Each call that was seen before with the same files gets the same answer again. shuffled: results come in any order. */
function recorder(k, shuffled = false) {
  const calls = [], waiting = []; let busy = false
  const next = async () => {
    if (busy || !waiting.length) return; busy = true; if (shuffled) await new Promise(setImmediate)
    const [args, done] = waiting.splice(shuffled ? random(waiting.length) : 0, 1)[0], [tool, a, inputs, outs] = args
    const key = JSON.stringify([tool, a, outs, Object.entries(inputs).map(([f, b]) => [f, typeof b === 'string' ? b : Buffer.from(b).toString('latin1')]).sort((x, y) => x[0] < y[0] ? -1 : 1)])
    calls.push(key); if (!k.known.has(key)) k.known.set(key, await k.exec(...args)); const r = k.known.get(key); if (r.out) outputs.push(r.out)
    done(r); setImmediate(() => { busy = false; next() })
  }
  return { calls, exec: (...args) => new Promise(done => { waiting.push([args, done]); next() }) }
}
/** All that a build says and gives, without times */
async function outcome(build, k, name, prog, units, shuffled) {
  const { calls, exec } = recorder(k, shuffled), steps = []; let r
  try { const { times, ...rest } = await build({ kit: name, ...prog, library: k.library, exec, units, step: (...x) => steps.push(x) }); assert.deepEqual(Object.keys(times).sort(), ['all', 'bind', 'compile', 'link']); r = rest } catch (e) {
    r = { error: e.constructor.name, message: e.message, title: e.title, problems: e.problems, tool: e.tool, out: e.out }
  }
  return { r, calls, steps }
}
const bytes = b => Buffer.from(b.buffer ?? b, b.byteOffset ?? 0, b.byteLength)
function same(a, b, what, warm) {
  // Kept results come at once: then units are named in another order, and more of them are known from the start.
  if (warm) for (const x of [a, b]) { x.calls.sort(); x.steps = x.steps.map(s => s[0]).sort() }
  assert.deepEqual(a.steps, b.steps, what); assert.deepEqual(a.calls.map(c => c.slice(0, 3000)), b.calls.map(c => c.slice(0, 3000)), what); assert.ok(a.calls.every((c, i) => c === b.calls[i]), what)
  for (const f of ['image', 'file', 'elf']) { assert.equal(!!a.r[f], !!b.r[f], what); if (a.r[f]) assert.ok(bytes(a.r[f]).equals(bytes(b.r[f])), `${what}: ${f}`) }
  const rest = ({ image, file, elf, registers, ...x }) => plain(x); assert.deepEqual(rest(a.r), rest(b.r), what)
}
async function compare(what, name, prog, units = [new Map(), new Map()]) {
  const k = await kit(name), warm = units[0].size > 0, a = await outcome(old.build, k, name, prog, units[0]), b = await outcome(now.build, k, name, prog, units[1]); same(b, a, what, warm); assert.deepEqual([...units[1].keys()].sort(), [...units[0].keys()].sort(), what); return b.r
}

const SAMPLES = [['climate_station', 'pico'], ['climate_station', 'pico', 'light-tasking'], ['climate_station', 'uno'], ['climate_station', 'esp32c3'], ['blink', 'pico'], ['blink', 'pico', 'light-tasking'], ['blink', 'uno'], ['blink', 'esp32c3'], ['spike1_pico', 'pico'], ['spike1_pico', 'pico', 'light-tasking'], ['two_tasks', 'pico', 'light-tasking'], ['two_tasks', 'pico'], ['two_tasks', 'uno']]
test('samples on all boards and runtimes: the same calls, images and messages', async () => {
  const units = {}; let built = 0
  for (const [name, tid, profile = 'light'] of SAMPLES) {
    const k = now.kitFor(tid, profile), prog = P.program(project(name, [tid], profile), tid); assert.equal(k, old.kitFor(tid, profile))
    const r = await compare(`${name} ${tid} ${profile}`, k, prog, units[k] ||= [new Map(), new Map()]); if (r.image) built++
  }
  assert.ok(built >= 10, `${built} images`)
})
test('the image does not depend on which unit is done first', async () => {
  const k = await kit('pico-tasking'), prog = P.program(project('two_tasks', ['pico'], 'light-tasking'), 'pico'), a = await outcome(old.build, k, 'pico-tasking', prog, new Map())
  for (let i = 0; i < 5; i++) { const b = await outcome(now.build, k, 'pico-tasking', prog, new Map(), true); assert.ok(bytes(a.r.file).equals(bytes(b.r.file))) }
})

const procedure = (decl, code, withs = '') => `with Board;\n${withs}\nprocedure Main is\n${decl}\nbegin\n   Board.Setup;\n${code}\nend Main;\n`
const blink = (docs, tid = 'uno') => { const p = project('blink', [tid]); Object.assign(p.docs, docs); return p }
const pair = (a, b, f, g) => ({ [`${a}#spec`]: `package ${a} is\nfunction ${f} return Integer;\nend ${a};\n`, [`${a}#body`]: `with ${b};\npackage body ${a} is\nX : Integer := ${b}.${g};\nfunction ${f} return Integer is (X);\nend ${a};\n` })
const array = n => `type B is mod 256; type Arr is array (Integer range 1 .. ${n}) of B with Volatile_Components; A : Arr;`
const BROKEN = {
  'errors in several units': { 'main#body': procedure('X : Integer := "a"; Y : Boolean := 3;', 'Z := 1;'), 'foo#spec': 'package Foo is\n   Limit : constant Integer := True;\nend Foo;\n' },
  'columns of a line with other letters': { 'main#body': procedure('ä : Integer := 0; B : Boolean := True; S : Wide_Wide_String := "𝄞ü";', 'ä := ä + ä + B + 1;') },
  'a syntax error': { 'main#body': 'procedure Main is\nbegin\n   if True the\n      null;\n   end if\nend Main;\n' },
  'no body': { 'foo#spec': 'package Foo is\n   pragma Elaborate_Body;\nend Foo;\n' },
  'a circle at the start': { ...pair('p1', 'p2', 'F', 'G'), ...pair('p2', 'p1', 'G', 'F'), 'main#body': procedure('Z : Integer with Volatile;', 'Z := P1.F + P2.G;', 'with P1, P2;') },
  'a fault of the compiler': { 'main#body': procedure('type I is interface; type A is new I with null record; X : A;', 'null;') },
  'too much RAM': { 'data#spec': `package Data is\n${array(3000)}\nend Data;\n`, 'main#body': procedure('', "for I in Data.A'Range loop Data.A (I) := Data.B (1); end loop;", 'with Data;') },
  'too much flash': { 'main#body': procedure('', 'System.Machine_Code.Asm (".zero 32700", Volatile => True);', 'with System.Machine_Code;') },
  'not on this board': { 'main#body': procedure('X : Interfaces.Unsigned_32 := 1 with Atomic;', 'X := Interfaces."+" (X, 1);', 'with Interfaces;') },
  'an unknown symbol': { 'main#body': procedure('procedure Blip with Import, Convention => C, External_Name => "blip";', 'Blip;') },
  'a unit that is not there': { 'main#body': procedure('', 'null;', 'with Nowhere.Else; with Ada.Text_IO;') },
  'units without a file': { 'main#body': procedure('type P is access Integer; procedure Free is new Ada.Unchecked_Deallocation (Integer, P); A : P;', 'A := new Integer; A.all := 1; Free (A);', 'with Ada.Unchecked_Deallocation;') },
  'warnings only': { 'main#body': procedure('X, Unused : Integer := 0;', 'if X = X then null; end if;') },
  'a project unit instead of one of the library': { 'machine#spec': 'package Machine is\n   Odd : Integer := True;\nend Machine;\n' },
  'no main procedure': { 'main#body': 'package Main is\nend Main;\n' }
}
test('odd and broken programs: the same messages at the same places', async () => {
  const errors = new Set(); let placed = 0
  for (const [what, docs] of Object.entries(BROKEN)) {
    const p = blink(docs), prog = P.program(p, 'uno'), r = await compare(what, 'uno', prog); if (r.error) errors.add(r.error)
    for (const m of r.problems || []) { const x = P.place(prog, m, 'uno'); assert.deepEqual(plain(x), plain(oldP.place(prog, m, 'uno')), what); if (x) placed++ }
  }
  assert.deepEqual([...errors].sort(), ['CompileError', 'Misfit']); assert.ok(placed > 10, `${placed} places`)
})
test('a compiler that breaks down or says nothing of use: the same error', async () => {
  const { library } = await kit('uno'), prog = P.program(project('blink', ['uno']), 'uno'), real = await kit('uno')
  for (const which of ['gnat1', 'gnatbind', 'ld.lld']) for (const answer of [{ code: 135, trap: 'unreachable', out: 'half a' }, { code: 1, out: 'no idea\n' }, { code: 3, out: '' }]) {
    const run = async build => { const { exec } = recorder(real); try { await build({ kit: 'uno', ...prog, library, exec: (t, ...x) => t === which ? Promise.resolve({ files: {}, memory: 0, ...answer }) : exec(t, ...x) }) } catch (e) { return [e.constructor.name, e.message, e.tool, e.out] } assert.fail('no error') }
    assert.deepEqual(await run(now.build), await run(old.build), which)
  }
  // An error of the page itself comes through, and the plan is given up
  await assert.rejects(now.build({ kit: 'uno', ...prog, library, exec: async () => { throw new TypeError('gone') } }), e => e instanceof TypeError && e.message === 'gone')
  await assert.rejects(now.build({ kit: 'none', ...prog, library, exec: real.exec }))
})
test('why the binder or the linker failed: real output cut and mixed', async () => {
  const k = await kit('uno'), units = [new Map(), new Map()], seen = new Set(), texts = [...new Set(outputs)].filter(s => s.length < 5000)
  const real = recorder(k), app = { 'main.adb': 'with P1;\n\nprocedure Main is\nbegin\n   null;\nend Main;\n', 'p1.ads': '-- package\npackage P1 is\nend P1;\n' }, pieces = ['Elaboration circularity detected', 'unit "p1 (spec)"', 'unit "main (body)"', 'unit "other (body)"', "will not fit in region 'data': overflowed by 12 bytes", "will not fit in region 'flash': overflowed by 1234567 bytes", "region 'ram': overflowed by 7 bytes", 'undefined symbol: blip', 'undefined symbol: __atomic_load_4', 'undefined symbol: __gnat_x', 'undefined symbol: ', 'cannot generate code for file p1.ads (package spec)', 'GNAT BUG DETECTED', 'Error detected at p1.ads:2:3', 'Error detected at /app/main.adb:4:11', 'file "x.ads" not found', '\n', '\n', ' ', '>>> referenced by main.adb']
  for (let i = 0; i < 400; i++) {
    let out = ''; if (i % 3) for (let n = 1 + random(9); n > 0; n--) out += pick(pieces); else { const l = pick(texts).split('\n'); for (let n = random(4); n > 0; n--) l.splice(random(l.length + 1), random(2), pick(pieces)); out = l.join('\n') }
    const tool = pick(['gnatbind', 'ld.lld', 'gnat1']), run = async (build, u) => { try { await build({ kit: 'uno', app, library: k.library, units: u, exec: (t, a, ...x) => t === tool && (t !== 'gnat1' || a.includes('/app/main.adb')) ? Promise.resolve({ code: 1, out, files: {}, memory: 0 }) : real.exec(t, a, ...x) }) } catch (e) { return plain([e.constructor.name, e.message, e.title ?? null, e.problems ?? null]) } assert.fail('no error') }
    const a = await run(old.build, units[0]); assert.deepEqual(await run(now.build, units[1]), a, JSON.stringify([tool, out])); seen.add(a[0] + a[2])
  }
  assert.deepEqual([...seen].sort(), ['CompileErrornull', 'Errornull', 'MisfitNot available on this board', 'MisfitToo large'])
})
test('crates: compiled with their switches, kept for later builds, blamed for their errors', async () => {
  const enc = s => new TextEncoder().encode(s), crate = (name, id, files, switches = []) => ({ name, id, files: Object.fromEntries(Object.entries(files).map(([f, s]) => [f, enc(s)])), switches, requires: [], specs: Object.fromEntries(Object.keys(files).filter(f => f.endsWith('.ads')).map(f => [f, files[f]])) })
  const low = crate('low', '1', { 'low.ads': 'package Low is\n   function Two return Integer;\nend Low;\n', 'low.adb': 'package body Low is\n   function Two return Integer is (2);\nend Low;\n' }, ['-gnat2022'])
  const high = (text, id = '1') => ({ ...crate('high', id, { 'high.ads': 'with Low;\npackage High is\n   function Three return Integer;\nend High;\n', 'high.adb': `package body High is\n   function Three return Integer is\n   begin\n      ${text}\n   end Three;\nend High;\n`, 'spare.ads': 'package Spare is\n   Bad : Integer := True;\nend Spare;\n' }), requires: ['low'] })
  const p = blink({ 'main#body': procedure('X : Integer := 0 with Volatile;', 'X := High.Three;', 'with High;') }), prog = P.program(p, 'uno'), units = [new Map(), new Map()], good = [low, high('return Low.Two + 1;')]
  const a = await compare('good', 'uno', { ...prog, crates: good }, units); assert.ok(a.image); const n = units[1].size; assert.ok([...units[1].keys()].includes('low@1,high@1/high.adb'))
  await compare('again', 'uno', { ...prog, crates: good }, units); assert.equal(units[1].size, n)
  for (const [what, text] of [['type', 'return True;'], ['bug', 'declare\n type I is interface; type A is new I with null record; X : A;\n begin return 1; end;']]) {
    const now = { ...prog, crates: [low, high(text, what)] }, r = await compare(what, 'uno', now, units); assert.equal(r.error, 'CompileError'); assert.equal(r.problems[0].crate, 'high')
    const x = P.places(now, r.problems, 'uno'); assert.deepEqual(plain(x), plain(r.problems.map(m => oldP.place(now, m, 'uno')))); assert.equal(x[0].code, 'crate-source'); assert.equal(x[0].doc, 'main#body'); assert.ok(x[0].tok > 0)
  }
  for (const [what, docs] of [['a file of the project hides one of a crate', { 'low#spec': 'package Low is\n   function Two return Integer is (22);\nend Low;\n' }], ['a file of the library is replaced', { 'machine#spec': project('blink').docs['board@uno#spec'] || 'package Machine is\nend Machine;\n' }]]) await compare(what, 'uno', { ...P.program(blink({ ...p.docs, ...docs }), 'uno'), crates: good }, units)
})

test('kits and arguments are those of before', () => {
  assert.deepEqual(plain(now.KITS), plain(old.KITS)); assert.deepEqual(Object.keys(now.KITS), Object.keys(old.KITS))
  for (const t of ['pico', 'uno', 'esp32c3', 'other']) for (const p of ['light', 'light-tasking', 'embedded', '']) assert.equal(now.kitFor(t, p), old.kitFor(t, p) ?? null)
  for (const k of Object.keys(old.KITS)) for (const more of [[], ['-I/crates']]) assert.deepEqual(now.compileArgs(now.KITS[k], [...now.KITS[k].flags, '-g'], '/app/x.adb', more), old.compileArgs(old.KITS[k], [...old.KITS[k].flags, '-g'], '/app/x.adb', more))
})
test('messages: real output, and the same cut and mixed', () => {
  const pieces = ['/app/main.adb:3:7: error: ', 'main.adb:1:2: ', 'x-y.ads:12:1: warning: ', '/lib/a.ads:7:9: (style) ', '[-gnatwu]', '\n', '\r\n', ' ', '"X"', 'conflicts with declaration at a.ads:3', ' at line 13', ' defined at main.adb:4', 'violation of restriction "No_Io" at /rts/gnat.adc:243', 'file s-valflt.ads not found', '"Ada.Streams" is not a predefined library unit', 'construct not allowed in configurable run-time mode', 'ü𝄞', 'in instantiation at ', 'pragma Restrictions (No_Exception_Propagation) in effect', ':', '9', 'error: ', 'info: ', 'not supported', '[restriction warning]', 'No_Tasking']
  const texts = [...new Set(outputs)].filter(s => s.length < 20000); assert.ok(texts.length > 10)
  for (const s of texts) assert.deepEqual(plain(now.messages(s)), plain(old.messages(s)), s)
  for (let i = 0; i < 6000; i++) {
    let s = ''; if (i % 2) for (let n = 1 + random(12); n > 0; n--) s += pick(pieces); else { s = pick(texts).slice(0, 1500).split('\n'); for (let n = random(4); n > 0; n--) s.splice(random(s.length + 1), random(2), pick(pieces) + pick(s)); s = s.join('\n') }
    assert.deepEqual(plain(now.messages(s)), plain(old.messages(s)), JSON.stringify(s))
  }
})
test('places, merging', () => {
  const texts = ['A := "ü𝄞" & B;\nwith High, Low;\n', 'package P is\r\n  X : Integer;\n\n-- end\nend P;', '', 'with\n Low;', "delay 1.0; Ada.Real_Time.Clock", 'Machine . Tasking', 'Machine.Taskings', 'ADA.Interrupts', 'x.ada.text_io', 'é']
  for (let i = 0; i < 3000; i++) {
    const app = {}, docs = {}; for (const n of ['main.adb', 'p.ads', 'q.adb'].slice(0, 1 + random(3))) { app[n] = pick(texts); docs[n] = n.replace(/\.ad/, '#') }
    const prog = { app, docs, main: 'main', absent: random(2) ? [] : ['x', 'yy'], crates: [{ name: 'low', requires: [], specs: { 'low.ads': '' } }, { name: 'high', requires: ['low'], specs: { 'high.ads': '' } }] }
    const l = Array.from({ length: 1 + random(4) }, () => ({ file: pick(['main.adb', 'p.ads', 'q.adb', 'z.ads']), line: 1 + random(6), col: 1 + random(20), severity: pick(['error', 'warning']), msg: pick(['odd', 'file "z.ads" not found', 'file "a b" not found', 'file "" not found']), ...(random(3) ? {} : { rule: 'No_Io' }), ...(random(3) ? {} : { crate: pick(['low', 'high', 'none']) }) }))
    const a = P.places(prog, l, 'uno'), b = l.map(m => oldP.place(prog, m, 'uno')); assert.deepEqual(plain(a), plain(b), JSON.stringify([app, l]))
    const x = [], y = []; for (const t of ['uno', 'pico', 'uno']) { const more = [...a, ...a].filter(Boolean).filter(() => random(3)).map(p => ({ ...p, targets: [t] })); P.merge(x, ...structuredClone(more)); for (const p of structuredClone(more)) oldP.merge(y, p) } assert.deepEqual(x, y)
  }
  for (const code of ['undefined', 'no-member', 'no-param', 'missing-with', 'range', 'pure', 'duplicate', 'syntax', 'runtime']) assert.equal(P.doubtful({ code }), oldP.doubtful({ code }))
})
test('programs of a project: the same files, main unit and missing crates', () => {
  for (const n of ['climate_station', 'blink', 'two_tasks', 'spike1_pico']) for (const t of ['pico', 'uno', 'esp32c3']) for (const crates of [[], ['bme280', 'gone'], ['gone']]) { const p = { ...project(n), crates }; assert.deepEqual(plain(P.program(p, t)), plain(oldP.program(p, t))); assert.deepEqual(P.program(p, t, data), oldP.program(p, t, data)) }
  const p = project('blink'), x = 'procedure X is\nbegin\n   null;\nend X;\n'
  for (const docs of [{}, { 'blink#body': x }, { 'blink#body': x, 'main#body': x }, { 'main#body': x, 'blink#body': x }, { 'main@uno#body': x }, { 'a.b_c#spec': x, 'zähler#body': x }]) assert.deepEqual(P.program({ ...p, docs }, 'uno'), oldP.program({ ...p, docs }, 'uno'), Object.keys(docs))
})
test('what does not fit is said in the same words', () => {
  const names = ['main', '_ada_main', '_ada_', 'jobs__bareTKB', 'a__b__2', 'a__b_c.17', 'x', null, '__3', 'q.', 'p__2a', 'mainly', 'über__x'], seen = new Set()
  for (let i = 0; i < 20000; i++) {
    const n = pick([10, 3000, 40000, 2000000]), frames = Array.from({ length: random(4) }, () => ({ size: random(n), name: pick(names) })).sort((a, b) => b.size - a.size), r = { flash: random(40000), ram: random(pick([2100, 300000])), stack: pick([null, 2048, 0]), tasks: !random(2), frames }, t = { short: 'Uno', flash: 32256 + random(3), ram: pick([2048, 264000, 1]) }
    const a = P.misfit(r, t); assert.equal(a, oldP.misfit(r, t), JSON.stringify([r, t])); seen.add(a && a.replace(/[\d,]+/g, 'n').slice(0, 30))
  }
  assert.ok(seen.size > 8)
})
test('stack frames, also of damaged files', async () => {
  const k = await kit('pico'), { r } = await outcome(now.build, k, 'pico', P.program(project('blink', ['pico']), 'pico'), new Map()), elf = bytes(r.elf); assert.deepEqual(plain(image.stackFrames(r.elf)), plain(oldImage.stackFrames(r.elf)))
  let good = 0, refused = 0; const attempt = f => { try { return plain(f()) } catch { return 'error' } }
  for (let i = 0; i < 1500; i++) { const e = Uint8Array.from(elf); for (let n = 0; n < 3; n++) e[random(i % 2 ? 52 : e.length)] = random(256); const a = attempt(() => oldImage.stackFrames(e)), b = attempt(() => image.stackFrames(e)); if (b === 'error') { if (a !== 'error' && a.length) refused++; continue } if (a !== 'error') { assert.deepEqual(b, a); good++ } }      // with a damaged header or name: an error instead of no frames, or of names from outside of the table
  assert.ok(good > 50, `${good} read`); assert.ok(refused < 10, `${refused} refused that could be read`)
})
test('a Pico image whose first block is damaged is refused', async () => {
  const k = await kit('pico'), prog = P.program(project('blink', ['pico']), 'pico'), real = recorder(k)
  const damaged = async (tool, ...x) => { const r = await real.exec(tool, ...x); if (tool !== 'ld.lld') return r; const elf = Uint8Array.from(r.files['/main.elf']), v = new DataView(elf.buffer), at = v.getUint32(28, true); for (let i = 0; i < v.getUint16(44, true); i++) { const p = at + 32 * i; if (v.getUint32(p, true) === 1 && v.getUint32(p + 12, true) === 0x10000000) elf[v.getUint32(p + 4, true) + 9] ^= 1 } return { ...r, files: { '/main.elf': elf } } }
  for (const b of [now.build, old.build]) await assert.rejects(b({ kit: 'pico', ...prog, library: k.library, exec: damaged }), /boot2 checksum is wrong/)
})

test('runtimes: states, comparisons and what switching means', () => {
  const ids = PROFILES.map(p => p.id), targets = [[], ['pico'], ['uno'], ['esp32c3'], ['uno', 'pico'], ['esp32c3', 'uno', 'pico']]
  for (const f of [facts, {}, { uno: facts.uno }]) for (const p of ids) {
    for (const t of ['pico', 'uno', 'esp32c3']) assert.deepEqual(R.on(f, t, p), Object.assign({ facts: null }, plainFacts(oldR.on(f, t, p))))
    for (const l of targets) {
      const a = R.described(f, l, p), b = oldR.described(f, l, p); assert.equal(a.other, b.other); assert.deepEqual(a.list.map(x => [x.t.id, x.kit]), b.list.map(x => [x.t.id, x.kit]))
      for (const q of ids) assert.deepEqual(R.compare(f, l, p, q), oldR.compare(f, l, p, q)); for (const s of oldR.STATEMENTS) assert.equal(R.higher(f, l, p, s.id), oldR.higher(f, l, p, s.id))
      for (const rule of ['No_Tasking', 'no_io', 'No_Dependence', 'ada', 'Ada.Streams', 'adam', 'system-x', 'GNAT.IO', 's-tpoben.ads', 's-valflt.ads', 'No_Recursion', '']) for (const x of [{ code: 'compiler', rule, targets: l }, { code: 'runtime', about: 'tasks', targets: l }]) assert.deepEqual(R.behind(f, { profile: p }, x), oldR.behind(f, { profile: p }, x), JSON.stringify([p, x]))
    }
  }
  for (const f of Object.values(facts)) for (const { id } of oldR.STATEMENTS) assert.deepEqual(R.reasons(f, id), oldR.reasons(f, id))
  const waits = 'with Ada.Finalization;\nprocedure Main is\n   X : Ada.Finalization.Controlled;\nbegin\n   delay 0.5;\nend Main;\n', plainNeeds = n => ({ ...n, needed: [...n.needed].map(([k, s]) => [k, [...s]]), lost: [...n.lost].map(([k, s]) => [k, [...s]]), lacking: [...n.lacking].map(([k, s]) => [k, [...s]]) })
  for (const p of [project('two_tasks', ['pico'], 'light-tasking'), project('climate_station'), blink({ 'main#body': waits }, 'pico'), blink({ 'main#body': waits + 'begin (;' }, 'pico')]) for (const a of ids) for (const b of ids) if (a !== b) assert.deepEqual(plainNeeds(R.needs(p, data, a, b, facts)), plainNeeds(oldR.needs(p, data, a, b)))
})
const plainFacts = ({ facts, ...x }) => ({ facts: facts || null, ...x })

test('costs: the same keys, names and places of every subprogram', () => {
  const blocks = `with Board;
procedure Main is
   generic type T is private; package Boxes is procedure Put (X : T); end Boxes;
   package body Boxes is procedure Put (X : T) is null; end Boxes;
   package Ints is new Boxes (Integer);
   function "+" (A, B : String) return String is (A & B);
   procedure Twice (A : Integer) is null;
   procedure Twice (A : Integer) is null;
   task Runner;
   task body Runner is begin null; end Runner;
   procedure Later (Ä : in out Integer; B : access Integer := null);
   procedure Later (Ä : in out Integer; B : access Integer := null) is begin null; end Later;
begin
   declare
      procedure Inner (A, B : Integer; C : Character := 'x');
      procedure Inner (A, B : Integer; C : Character := 'x') is begin null; end Inner;
      function Inner return Integer; function Inner return Integer is (1);
   begin
      Inner (1, 2);
   end;
   declare
      procedure Inner (A, B : Integer; C : Character := 'x');
      procedure Inner (A, B : Integer; C : Character := 'x') is begin null; end Inner;
   begin
      Inner (1, 2);
   end;
end Main;
`
  let n = 0
  for (const [p, t] of [[project('climate_station'), 'pico'], [project('climate_station'), 'uno'], [project('two_tasks', ['pico'], 'light-tasking'), 'pico'], [project('spike1_pico', ['pico']), 'pico'], [project('blink'), 'uno'], [example('figures', 'uno', 'light'), 'uno'], [example('turns', 'pico', 'light-tasking'), 'pico'], [blink({ 'main#body': blocks }), 'uno'], [blink({ 'main#body': 'procedure Main is\n procedure P (' }), 'uno']]) {
    const w = analyse(p, data).worlds.get(t), prog = P.program(p, t), a = C.keys(w), b = oldC.keys(w); assert.deepEqual([...a.values()], [...b.values()]); assert.ok([...a.keys()].every((s, i) => s === [...b.keys()][i])); for (const s of a.keys()) assert.equal(C.path(s), oldC.path(s))
    assert.deepEqual(C.declarations(w, prog), oldC.declarations(w, prog)); n += a.size
    const [f] = Object.keys(prog.docs), less = { ...prog, docs: { [f]: prog.docs[f] } }; assert.deepEqual(C.declarations(w, less), oldC.declarations(w, less))
  }
  assert.ok(n > 60, `${n} keys`)
})
test('calls that make no sense are errors, and the module goes on', async () => {
  const m = await load('build'), bad = (name, args, data) => assert.throws(() => m.exchange(name, args, data), e => e.name === 'CONSTRAINT_ERROR')
  bad('nothing', null); bad('next', { plan: 999999, job: 1, code: 0, out: '', trapped: false }); bad('files', { name: 'x', target: 'uno', docs: ['odd'], wanted: [], here: [], known: [] })
  const args = { kit: 'uno', main: 'main', lib: [], rts: [], crates: [], texts: [['main.adb', 0]] }, a = m.call('start', args), b = m.call('start', args); assert.ok(b.plan > a.plan); assert.equal(a.run.length, 1); bad('next', { plan: a.plan, job: 7, code: 0, out: '', trapped: false })
  m.call('forget', a.plan); m.call('forget', a.plan); bad('next', { plan: a.plan, job: 1, code: 0, out: '', trapped: false }); assert.equal(m.call('next', { plan: b.plan, job: 1, code: 3, out: '', trapped: false }).end.failed, 1); m.call('forget', b.plan)
})
test('very large files and long lines do not end a module', () => {
  // The stack of a module has 1 MB. One that overflows stays broken, so later calls are tried too.
  const p = blink({ 'main#body': procedure('procedure Low is null;', '   null;  --  0123456789\n'.repeat(60000) + '   Low;'), 'extra#spec': 'package Extra is\n   procedure Run;\nend Extra;\n' }), w = analyse(p, data).worlds.get('uno'), prog = P.program(p, 'uno')
  assert.ok(prog.app['main.adb'].length > 1.3e6); assert.deepEqual(C.declarations(w, prog), oldC.declarations(w, prog)); assert.equal(C.keys(analyse(project('blink'), data).worlds.get('uno')).size > 0, true)
  const long = `main.adb:1:2: error: violation of restriction No_Io ${'x'.repeat(8e5)}\n`; assert.deepEqual(plain(now.messages(long)), plain(old.messages(long))); assert.equal(now.messages('main.adb:1:2: odd').length, 1)
  const at = { file: 'main.adb', line: 60000, col: 5, severity: 'error', msg: 'odd' }; assert.deepEqual(plain(P.place(prog, at, 'uno')), plain(oldP.place(prog, at, 'uno')))
})
test('the same findings many times and from several targets: each once, in the order of before', async () => {
  const l = Array.from({ length: 3000 }, (_, i) => ({ file: 'main.adb', line: 1 + random(40), col: 1 + random(9), msg: `odd ${random(5)}` })), out = l.map(m => `main.adb:${m.line}:${m.col}: warning: ${m.msg}\n`).join('') + 'main.adb:1:1: error: end\n'
  const run = async build => { try { await build({ kit: 'uno', app: { 'main.adb': '', 'p.adb': '' }, library: { get: () => null, list: () => [] }, exec: async () => ({ code: 1, out, files: {}, memory: 0 }) }) } catch (e) { return e.problems } }, a = await run(now.build); assert.deepEqual(plain(a), plain(await run(old.build)))
  const x = [], y = []; for (const t of ['uno', 'pico']) { const more = a.map(m => ({ doc: pick(['main#body', 'main#spec']), tok: m.line, msg: m.msg, severity: m.severity, targets: [t] })); P.merge(x, ...structuredClone(more)); for (const m of structuredClone(more)) oldP.merge(y, m) } assert.deepEqual(x, y); assert.ok(x.length < a.length)
})
