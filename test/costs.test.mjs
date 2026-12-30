// SPDX-License-Identifier: AGPL-3.0-or-later
// Costs of subprograms: the real compiler builds the programs in test/costs, the Ada module reads the result.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project, analyse, library as data } from './helpers.mjs'
import { program as example } from './costs/programs.mjs'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { build, kitFor } from '../src/compiler/driver.js'
import { stackFrames } from '../src/compiler/image.js'
import { unpack } from '../src/compiler/tools.js'
import { program } from '../src/platform/program.js'
import { measure, keys } from '../src/platform/costs.js'
import { load } from '../src/core/ada.js'
import { elf } from './disasm/objdump.mjs'

const dir = fileURLToPath(new URL('../compiler', import.meta.url)), kits = {}
const kit = k => kits[k] ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map), 2) } })()
after(async () => { for (const k of Object.values(kits)) (await k).close() })
const figures = (tid, profile = 'light') => example(profile === 'light' ? 'figures' : 'turns', tid, profile)
const plain = exec => (t, a, ...x) => exec(t, a.filter(s => s !== '-g'), ...x)
async function costs(p, tid, exec = x => x) {
  const name = kitFor(tid, p.profile), k = await kit(name), prog = program(p, tid), r = await build({ kit: name, ...prog, library: k.library, exec: exec(k.exec) }), w = analyse(p, data).worlds.get(tid)
  const m = await measure(r.elf, w, prog, r.stack), find = key => { const l = [...m.of].filter(([x]) => x.startsWith(key)); assert.equal(l.length, 1, `${key}: ${l.map(x => x[0])}`); return l[0][1] }
  return { r, w, ...m, find, one: key => { const x = find(key); assert.equal(x.own.length, 1, key); return x.own[0] } }
}

for (const tid of ['pico', 'uno', 'esp32c3']) test(`figures of overloads, nested ones, instances and recursion, ${tid}`, async () => {
  const c = await costs(figures(tid), tid), { one, find } = c, lead = tid === 'uno' ? 2 : 0
  // Overloads: each name in the image belongs to the declaration with these parameters
  assert.deepEqual(['figures.add (integer)', 'figures.add (count)', 'figures.add (integer; integer)', 'figures.add (integer) integer'].map(k => c.of.get(k).own[0].name), ['figures__add', 'figures__add__2', 'figures__add__3', 'figures__add__4'])
  assert.ok(find('figures.child.add (').inlined); assert.equal(find('figures.child.add (').own.length, 0); assert.deepEqual(find('figures.child.add (').into.map(s => s.name), ['_ada_main'])
  assert.equal(one('figures.outer.inner.innermost').name, 'figures__outer__inner__innermost'); assert.equal(one('figures.outer.inner (boolean)').name, 'figures__outer__B_2__inner')
  assert.ok(find('figures."+"').inlined); assert.ok(find('figures.small').inlined)
  { const { place, places, code, ...d } = find('figures.never_called'); assert.deepEqual(d, { own: [], inlined: false, into: [] }); assert.equal(place.file, '/app/figures.adb'); assert.match(program(figures(tid), tid).app['figures.adb'].split('\n')[place.first - 1], /procedure Never_Called/) }
  assert.deepEqual(find('figures.counters.bump').own.map(s => s.title), ['Figures.Child.By_Two.Bump', 'Figures.Child.By_Three.Bump'])
  assert.equal(one('figures.child.exchange').name, 'figures__child__exchange'); assert.equal(one('figures.swap').name, 'figures__child__exchange')
  assert.equal(one('main').name, '_ada_main')
  // Stack
  assert.ok(one('figures.large').stack >= 200 * (tid === 'uno' ? 2 : 4)); assert.equal(one('figures.large').total, one('figures.large').stack + (tid === 'uno' ? 2 : 0)); assert.equal(one('figures.large').atLeast, false)
  assert.equal(one('figures.again').total, null); assert.deepEqual(one('figures.again').why.map(x => x.what), ['recursion']); assert.equal(one('figures.odd').total, null); assert.equal(one('main').total, null)
  assert.ok(one('figures.sized').dynamic); assert.ok(one('figures.sized').atLeast); assert.deepEqual(one('figures.sized').why.map(x => x.what), ['data'])
  for (const k of ['figures.through', 'figures.any']) { assert.ok(one(k).atLeast, k); assert.deepEqual(one(k).why.map(x => [x.what, c.all[x.at].name]), [['calls', k.replace('.', '__')]]) }
  const add = c.all.find(s => s.name === 'figures__add__3'), called = c.all.find(s => s.name === 'figures__add'); assert.ok(add.calls.includes(c.all.indexOf(called))); assert.ok(add.total > add.stack)
  assert.ok(called.failing.total > called.total, 'a check that fails calls the last chance handler')
  // What LLVM notes about frames has to agree
  const by = new Map(c.all.map(s => [s.name, s])); let n = 0; for (const f of stackFrames(c.r.elf)) if (by.has(f.name)) { n++; assert.equal(by.get(f.name).stack - lead, f.size, f.name) } assert.ok(n > 15)
})
test('tasks and protected operations', async () => {
  const p = figures('pico', 'light-tasking'), c = await costs(p, 'pico')
  assert.equal(c.one('turns.worker').name, 'turns__workerTKB'); assert.ok(c.find('turns.guard.set').inlined); assert.match(c.one('turns.guard.wait').name, /^turns__guard__wait_E/)
})
test('the image is the same with and without the lines in the ELF file', async () => {
  for (const tid of ['pico', 'uno', 'esp32c3']) { const p = figures(tid), a = await costs(p, tid), b = await costs(p, tid, plain); assert.deepEqual(a.r.image, b.r.image); assert.deepEqual(a.all.map(s => ({ ...s, files: 0, units: 0 })), b.all.map(s => ({ ...s, files: 0, units: 0 }))); assert.ok(b.all.every(s => !s.files.length)); assert.ok(a.one('main').files.some(f => /figures/.test(f))); assert.ok([...b.of.values()].every(x => !x.inlined)) }
})
test('every subprogram of the samples has figures or a reason', async () => {
  for (const [name, tid, profile] of [['climate_station', 'pico'], ['climate_station', 'uno'], ['two_tasks', 'pico', 'light-tasking']]) {
    const c = await costs(project(name, [tid], profile), tid); assert.ok([...c.of.values()].filter(x => x.own.length || x.inlined).length > 3, name)
    const main = c.one('main'); assert.ok(main.total > main.stack && main.instructions > 20 && main.size >= 2 * main.instructions)
  }
})
test('Blink on the ESP32-C3', async () => {
  const s = (await costs(project('blink', ['esp32c3'], 'light'), 'esp32c3')).one('main'); assert.deepEqual([s.stack, s.total, s.atLeast], [16, 16, false]); assert.ok(s.instructions > 8 && s.size >= 2 * s.instructions && s.size <= 4 * s.instructions)
})
test('a key survives edits elsewhere', () => {
  const p = figures('uno'), of = () => [...keys(analyse(p, data).worlds.get('uno')).values()].filter(k => k.startsWith('figures.add')), a = of(); assert.equal(a.length, 4)
  p.docs['figures#body'] = p.docs['figures#body'].replace('Sink := N;', 'Sink := N + 1; Sink := N;'); assert.deepEqual(of(), a)
})
/** An ELF file with one subprogram, "made", of these halfwords. */
const thumb = (...code) => made(40, code), riscv = (...code) => made(243, code.flatMap(x => (x & 3) === 3 ? [x & 0xffff, x >>> 16] : [x]))
function made(machine, code) {
  const b = new DataView(new ArrayBuffer(300)), names = '\0made\0', part = (i, category, flags, offset, size, link) => [0, category, flags, 0, offset, size, link].forEach((x, k) => b.setUint32(100 + 40 * i + 4 * k, x, true))
  b.setUint32(0, 0x464c457f, true); b.setUint8(4, 1); b.setUint8(5, 1); b.setUint16(18, machine, true); b.setUint32(32, 100, true); b.setUint16(46, 40, true); b.setUint16(48, 4, true); code.forEach((x, i) => b.setUint16(52 + 2 * i, x, true))
  part(1, 1, 4, 52, 2 * code.length, 0); part(2, 2, 0, 260, 32, 3); part(3, 3, 0, 292, names.length, 0); [...names].forEach((c, i) => b.setUint8(292 + i, c.charCodeAt(0)))
  b.setUint32(276, 1, true); b.setUint32(280, machine === 40 ? 1 : 0, true); b.setUint32(284, 2 * code.length, true); b.setUint8(288, 0x12); b.setUint16(290, 1, true); return new Uint8Array(b.buffer)
}
test('arithmetic with the smallest integer does not stop the analysis', async () => {
  const m = await load('costs'), made = (...code) => m.exchange('analyse', { declared: [] }, thumb(...code)).value.subprograms[0]
  // movs r0, #1; lsls r0, r0, #31 and then: negs r0, r0 | subs r1, r1, r0 with r1 = 0 | add sp, r0; push {r4}
  const usual = made(0xb510, 0xbd10); assert.equal(usual.stack, 8); assert.equal(usual.dynamic, false)
  for (const rest of [[0x4240], [0x2100, 0x1a09]]) { const s = made(0x2001, 0x07c0, ...rest, 0x4770); assert.equal(s.stack, 0); assert.equal(s.dynamic, false) }
  for (const to of [[], [0x3801]]) { const s = made(0x2001, 0x07c0, ...to, 0x4485, 0xb410, 0x4770); assert.equal(s.stack, 4); assert.equal(s.dynamic, true, 'no such stack exists') }
})
test('RISC-V: how the stack pointer moves, and what is not known', async () => {
  const m = await load('costs'), see = (...code) => m.exchange('analyse', { declared: [] }, riscv(...code)).value.subprograms[0], RET = 0x8082, up = 0x6105, i = (imm, rs, f, rd, op) => (imm << 20 | rs << 15 | f << 12 | rd << 7 | op) >>> 0
  const exact = (s, stack, n) => { assert.equal(s.stack, stack); assert.equal(s.dynamic, false); assert.equal(s.atLeast, false); assert.deepEqual(s.why, []); if (n) assert.equal(s.instructions, n) }
  exact(see(0x1101, up, RET), 32, 3)                                                  // c.addi sp,-32; c.addi16sp sp,32
  exact(see(i(-48, 2, 0, 2, 0x13), i(48, 2, 0, 2, 0x13), RET), 48, 3)                  // addi sp,sp,-48
  exact(see(0x000012b7, 0x40510133, 0x00510133, RET), 4096, 4)                         // lui t0,1; sub sp,sp,t0; add sp,sp,t0
  exact(see(RET), 0, 1)
  const by = see(0x40a10133, RET); assert.ok(by.dynamic); assert.ok(by.atLeast); assert.deepEqual(by.why.map(x => x.what), ['data'])      // sub sp,sp,a0
  const at = see(0x1101, 0x9502, up, RET); assert.equal(at.stack, 32); assert.ok(at.atLeast); assert.deepEqual(at.why.map(x => x.what), ['calls'])      // jalr a0
  const odd = see(0x1101, 0x0000000b, up, RET); assert.ok(odd.atLeast); assert.deepEqual(odd.why.map(x => x.what), ['unknown'])      // an instruction of some other chip
  for (const x of [i(0, 10, 3, 10, 0x03), i(0, 10, 7, 10, 0x03), 0x00a53023, 0x00a52263]) assert.deepEqual(see(0x1101, x, up, RET).why.map(x => x.what), ['unknown'], x.toString(16))      // ld, a load and a branch that do not exist, sd
  const rom = see(0x400007b7, i(0x40, 15, 0, 0, 0x67)); assert.ok(rom.atLeast, 'a jump into the ROM'); assert.deepEqual(rom.why.map(x => x.what), ['calls'])
  const to = see(0x1101, 0x8502, up, RET); assert.ok(to.atLeast, 'jr a0 may go anywhere')
})
test('RISC-V: tables of jumps, large frames, alignment, calls at the end, arithmetic of the runtime', async () => {
  const c = await costs(example('shapes', 'esp32c3'), 'esp32c3'), { one } = c, by = n => c.all.find(s => s.name === n)
  for (const [k, stack] of [['shapes.choose', 16], ['shapes.page', 4016], ['shapes.lined_up', 176], ['shapes.last', 0]]) { assert.equal(one(k).stack, stack, k); assert.equal(one(k).atLeast, false, k); assert.equal(one(k).dynamic, false, k) }
  assert.equal(one('shapes.choose').total, 16 + one('shapes.page').total, 'the table leads to every case'); assert.equal(one('shapes.last').total, one('figures.large').total, 'a jump at the end leaves nothing on the stack')
  for (const k of ['shapes.ping', 'shapes.pong']) { assert.equal(one(k).total, 16, k); assert.equal(one(k).atLeast, false, k) }      // jumps back and forth
  assert.deepEqual(one('shapes.hand_over').why.map(x => x.what), ['calls']); assert.ok(one('shapes.hand_over').atLeast)
  for (const k of ['__divsf3', '__divdf3', '__muldf3', '__divdi3', '__moddi3', '__adddf3']) { assert.equal(by(k).atLeast, false, k); assert.ok(by(k).instructions > 25, k) }
  assert.ok(!c.all.some(s => s.why.some(w => w.what === 'unknown')))
})
test('stacks of tasks', async () => {
  const c = await costs(example('jobs', 'pico', 'light-tasking'), 'pico'), task = k => c.find(`jobs.${k} (`).task, told = k => task(k).stacks.map(({ name, count, size, fits }) => [name, count, size, fits])
  assert.deepEqual(told('bare'), [['Jobs.Bare', 1, 4096, 'yes']], 'the default of the runtime'); assert.deepEqual(told('counted'), [['Jobs.Counted', 1, 1536, 'yes']]); assert.deepEqual(told('short'), [['Jobs.Short', 1, 1024, 'no']])
  assert.deepEqual(told('endless'), [['Jobs.Endless', 1, 2048, 'unknown']]); assert.equal(task('endless').total, null); assert.deepEqual(task('endless').why.map(x => x.what), ['recursion'])
  assert.deepEqual(told('plain'), [['Jobs.C', 3, 700, 'yes'], ['Jobs.D.One', 1, 700, 'yes'], ['Jobs.E.First', 1, 700, 'yes'], ['Jobs.E.Second', 1, 700, 'yes'], ['Jobs.F.Extra', 1, 700, 'yes']], 'also what a tagged type inherits, and in a variant'); assert.deepEqual(told('shops.clerk'), [['Jobs.Shop.Clerk', 1, 800, 'yes']])
  assert.deepEqual(told('tiny'), [['Jobs.D.Two', 1, 512, 'yes']], 'a discriminant that does not matter, and the least the runtime takes'); assert.deepEqual(told('sized'), [], 'known only when the program runs'); assert.ok(task('sized').total > 0)
  // More than the body: the runtime's part around it, and 36 bytes that an interrupt saves
  const body = c.one('jobs.bare'); assert.equal(task('bare').saved, 36); assert.ok(task('bare').total > body.total + 36); assert.equal(task('bare').atLeast, false); assert.equal(c.one('jobs.wait').name, 'jobs__wait'); assert.equal(c.find('jobs.wait (').task, undefined)
  assert.ok(c.start.atLeast && c.start.total > 36 && c.start.fits === 'unknown'); assert.ok(c.start.why.length)
  const none = await costs(example('figures', 'pico'), 'pico'); assert.equal(none.start, undefined)
})
test('with the embedded runtime, what handles exceptions counts only once a check fails', async () => {
  const p = project('blink', ['pico'], 'embedded'); p.docs['main#body'] = 'with Work;\nprocedure Main is\n   X : Integer := 3;\nbegin\n   Work.Own (X);\nend Main;\n'
  p.docs['work#spec'] = 'package Work is\n   task Often with Storage_Size => 1024;\n   procedure Own (X : in out Integer) with No_Inline;\nend Work;\n'
  p.docs['work#body'] = 'with Ada.Real_Time; use Ada.Real_Time;\npackage body Work is\n   procedure Own (X : in out Integer) is\n   begin\n      if X > 5 then\n         raise Program_Error with "big";\n      end if;\n      X := X + 1;\n   exception\n      when Constraint_Error => X := 0;\n   end Own;\n   task body Often is\n      T : Time := Clock;\n      N : Integer := 0;\n   begin\n      loop\n         T := T + Milliseconds (5);\n         delay until T;\n         Own (N);\n      end loop;\n   end Often;\nend Work;\n'
  const c = await costs(p, 'pico'), t = c.find('work.often').task, own = c.one('work.own'); assert.ok(t.total > 36 && t.total < 400, String(t.total)); assert.equal(t.failing.total, null); assert.ok(own.total < 100 && own.failing.total === null)
  assert.notEqual(t.stacks[0].fits, 'no')
})
test('it is not certain that a stack fits if the need after a failed check has no limit', async () => {
  const p = project('blink', ['pico'], 'light-tasking'); p.docs['main#body'] = 'with Odd;\nprocedure Main is\nbegin\n   loop\n      Odd.V := Odd.V / 2;\n   end loop;\nend Main;\n'
  p.docs['odd#spec'] = 'with System;\npackage Odd is\n   V : Integer := 0 with Volatile;\n   task Fast with Storage_Size => 1024;\n   procedure Handle (M : System.Address; L : Integer) with Export, Convention => C, External_Name => "__gnat_last_chance_handler", No_Return;\nend Odd;\n'
  p.docs['odd#body'] = 'package body Odd is\n   function Again (N : Integer) return Integer with No_Inline;\n   function Again (N : Integer) return Integer is (if N < 2 then V else Again (N - 1) * V + Again (N - 2));\n   procedure Handle (M : System.Address; L : Integer) is\n   begin\n      loop\n         V := Again (L);\n      end loop;\n   end Handle;\n   task body Fast is\n   begin\n      loop\n         V := V + 1;\n      end loop;\n   end Fast;\nend Odd;\n'
  const t = (await costs(p, 'pico')).find('odd.fast').task; assert.equal(t.atLeast, false); assert.ok(t.total < 1024); assert.equal(t.failing.total, null); assert.deepEqual(t.stacks.map(k => k.fits), ['unknown'])
})
test('RISC-V: an instruction written as a number', async () => {
  const p = project('blink', ['esp32c3'], 'light'); p.docs['main#body'] = 'with System.Machine_Code;\nprocedure Main is\n   procedure Odd with No_Inline;\n   procedure Odd is\n   begin\n      System.Machine_Code.Asm (".word 0x0000000b", Volatile => True);\n   end Odd;\n   procedure Later (N : Integer) with No_Inline;\n   procedure Later (N : Integer) is\n   begin\n      System.Machine_Code.Asm ("mv a5, a0" & ASCII.LF & ".word 0x0000000b", Volatile => True);\n   end Later;\nbegin\n   Odd;\n   Later (1);\nend Main;\n'
  const c = await costs(p, 'esp32c3'); for (const k of ['main.odd', 'main.later']) { const s = c.one(k); assert.ok(s.atLeast, k); assert.deepEqual(s.why.map(x => x.what), ['unknown'], k) }
})
test('what is not a program for these processors is refused', async () => {
  const m = await load('costs'); assert.throws(() => m.exchange('analyse', {}, new Uint8Array(100)), /not a 32-bit little-endian ELF file/); assert.throws(() => m.exchange('analyse', {}, new Uint8Array(0)), /ELF/)
})
test('the time for a large subprogram grows with its size, also if another one ends in a jump to it', async () => {
  // Start: b Large; Large: nop, …, bx lr
  const m = await load('costs'), analyse = n => { const code = Buffer.alloc(4 + 2 * n, Buffer.from('00bf', 'hex')); code.set(Buffer.from('ffe7', 'hex')); code.set(Buffer.from('7047', 'hex'), 2 + 2 * n); return m.exchange('analyse', { declared: [], room: 0 }, elf('thumb', code, [{ name: '$t', at: 0 }, { name: 'start', at: 0, size: 2, info: 2 }, { name: 'large', at: 2, size: 2 * n + 2, info: 2 }])).value.subprograms }
  assert.deepEqual(analyse(1000).map(s => [s.name, s.instructions, s.total, s.atLeast]), [['start', 1, 0, false], ['large', 1001, 0, false]])
  const time = n => Math.min(...[1, 2, 3].map(() => { const t = performance.now(); analyse(n); return performance.now() - t })); time(4000)
  const few = time(4000), many = time(32000); assert.ok(many < 32 * few, `${few} ms for 4,000 instructions, ${many} ms for 32,000`)
})
