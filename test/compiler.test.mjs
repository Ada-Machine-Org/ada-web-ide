// SPDX-License-Identifier: AGPL-3.0-or-later
// The real compiler from compiler/, run in Node: the same code the page calls from its workers.
import test, { after } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project } from './helpers.mjs'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'
import { build, compileArgs, kitFor, KITS, messages, CompileError, Misfit } from '../src/compiler/driver.js'
import { unpack } from '../src/compiler/tools.js'
import { program, place, merge, misfit } from '../src/platform/program.js'
import { target } from '../src/platform/targets.js'
import { docId, importProject } from '../src/platform/project.js'
import { lex } from '../src/ada/syntax.js'

const dir = fileURLToPath(new URL('../compiler', import.meta.url)), kits = {}
const kit = k => kits[k] ||= (async () => { const library = unpack(gunzipSync(fs.readFileSync(`${dir}/${k}.pack.gz`))); return { library, ...await pool(dir, Object.fromEntries(library.map)), units: new Map() } })()
after(async () => { for (const k of Object.values(kits)) (await k).close() })
const compile = async (p, tid, profile = 'light') => { const name = kitFor(tid, profile), { library, exec, units } = await kit(name), prog = program(p, tid); return { prog, r: await build({ kit: name, ...prog, library, exec, units }) } }
const failing = async (p, tid) => { const prog = program(p, tid); try { await compile(p, tid) } catch (e) { assert.ok(e instanceof CompileError, e.stack); return e.problems.map(m => place(prog, m, tid)) } assert.fail('it compiled') }
const token = (p, x) => lex(p.docs[x.doc]).toks[x.tok].s

test('every sample compiles for every target that has a kit, without a remark', async () => {
  for (const [name, tid, profile] of [['climate_station', 'pico'], ['climate_station', 'uno'], ['blink', 'pico'], ['blink', 'uno'], ['spike1_pico', 'pico'], ['two_tasks', 'pico', 'light-tasking']]) {
    const { r } = await compile(project(name, [tid], profile), tid, profile); assert.deepEqual(r.problems, [], `${name} ${tid}`); assert.ok(r.flash > 200 && r.ram > 0)
    if (tid === 'pico') assert.equal(new DataView(r.file.buffer, r.file.byteOffset).getUint32(0, true), 0x0A324655); else assert.match(new TextDecoder().decode(r.file), /^:10/)
  }
})
test('the image does not depend on the layout or on an earlier build', async () => {
  const p = project('climate_station'), a = (await compile(p, 'uno')).r, q = { ...p, docs: Object.fromEntries(Object.entries(p.docs).map(([d, t]) => [d, t.replace(/\n +/g, '\n')])) }
  assert.deepEqual((await compile(q, 'uno')).r.image, a.image)
})
test('errors of all units arrive at their tokens', async () => {
  const p = project('climate_station'), main = 'main#body', other = 'climate#body'
  p.docs[main] = p.docs[main].replace('Healthy : Boolean;', 'Healthy : Boolean := 3;'); const i = p.docs[other].lastIndexOf('return'); assert.ok(i > 0); p.docs[other] = p.docs[other].slice(0, i) + 'return "x" & ' + p.docs[other].slice(i + 6)
  const l = await failing(p, 'pico'); assert.deepEqual([...new Set(l.map(x => x.doc))].sort(), [other, main]); assert.equal(token(p, l.find(x => x.doc === main)), '3')
  const m = []; for (const x of [...l, ...await failing(p, 'uno')]) merge(m, x); assert.deepEqual(m.find(x => x.doc === main).targets, ['pico', 'uno'])
})
test('units the program does not use are checked, but not linked', async () => {
  const p = project('blink', ['uno']), before = (await compile(p, 'uno')).r; p.docs['spare#spec'] = 'package Spare is\n   Limit : constant Integer := 7;\n   procedure Reset;\nend Spare;\n'; p.docs['spare#body'] = 'package body Spare is\n   procedure Reset is null;\nend Spare;\n'
  assert.deepEqual((await compile(p, 'uno')).r.image, before.image)
  p.docs['spare#spec'] = p.docs['spare#spec'].replace('7', 'True'); const l = await failing(p, 'uno'); assert.equal(l[0].doc, 'spare#spec'); assert.equal(token(p, l[0]), 'True')
})
test('a board variant is compiled only for its target', () => {
  const p = project('climate_station'), a = program(p, 'pico'), b = program(p, 'uno'); assert.equal(a.docs['board.adb'], 'board@pico#body'); assert.equal(b.docs['board.adb'], 'board@uno#body'); assert.equal(a.main, 'main')
  const own = { ...p, name: 'Station', docs: { ...p.docs, 'station#body': p.docs['main#body'] } }; delete own.docs['main#body']; assert.equal(program(own, 'pico').main, 'station')
})
test('messages: columns count characters, further lines join, others are left out', () => {
  assert.deepEqual(messages('/app/main.adb:3:7: error: expected type "A"\n/app/main.adb:3:7: error: found type "B"\nmain.adb:9:1: warning: odd [-gnatwu]\nblah\n'), [{ file: 'main.adb', line: 3, col: 7, severity: 'error', msg: 'expected type "A", found type "B"' }, { file: 'main.adb', line: 9, col: 1, severity: 'warning', msg: 'odd' }])
  const prog = { app: { 'main.adb': 'A := "ü" & B;\n' }, docs: { 'main.adb': 'main#body' }, main: 'main' }; assert.equal(place(prog, { file: 'main.adb', line: 1, col: 12, severity: 'error', msg: '' }, 'uno').tok, 4)
  assert.equal(place(prog, { file: 'machine.ads', line: 1, col: 1, severity: 'warning', msg: '' }, 'uno'), null); assert.match(place(prog, { file: 'machine.ads', line: 1, col: 1, severity: 'error', msg: 'x' }, 'uno').msg, /machine\.ads:1: x/)
})
test('only combinations with a runtime count as compiled', () => { assert.equal(kitFor('pico', 'embedded'), null); assert.equal(kitFor('esp32c3', 'light-tasking'), null); for (const [t, r] of [['pico', 'light'], ['pico', 'light-tasking'], ['uno', 'light']]) assert.ok(fs.existsSync(`${dir}/${kitFor(t, r)}.pack.gz`)) })
test('interrupt handlers on the Uno: registers saved, also callable through an access value', async () => {
  const { exec } = await kit('uno'), args = compileArgs(KITS.uno, KITS.uno.flags, '/app/handlers.adb').flatMap(a => a === '-emit-llvm' ? [] : a === '-c' ? ['-S'] : [a])
  const compiled = async (profile, attribute) => {
    const spec = `package Handlers is\n   Ticks : Integer := 0 with Volatile;\n   ${profile};\n   pragma Export (C, H, "__vector_16");\n   pragma Machine_Attribute (H, "${attribute}");\n   procedure Go;\n   pragma Export (C, Go, "go");\nend Handlers;\n`
    const body = `package body Handlers is\n   type Reference is access procedure with Convention => C;\n   ${profile} is\n   begin\n      Ticks := 1;\n   end H;\n   procedure Run (R : Reference) is\n   begin\n      R.all;\n   end Run;\n   procedure Go is\n   begin\n      ${/\(/.test(profile) ? 'H (1)' : "Run (H'Access)"};\n      Ticks := 11;\n   end Go;\nend Handlers;\n`
    const r = await exec('gnat1', args, { '/app/handlers.ads': spec, '/app/handlers.adb': body }, ['/handlers.s']); assert.equal(r.code, 0, r.out)
    const s = new TextDecoder().decode(r.files['/handlers.s']), part = name => new RegExp(`^${name}:([^]*?)^\\.Lfunc_end`, 'm').exec(s)[1]; return { out: r.out, handler: part('__vector_16'), go: part('go') }
  }
  for (const attribute of ['signal', 'interrupt']) {
    const { handler, go } = await compiled('procedure H', attribute); assert.match(handler, /\breti\b/); assert.match(handler, /in\tr0, 63/); assert.equal(/\bsei\b/.test(handler), attribute === 'interrupt'); assert.match(go, /ldi\tr24, 11[^]*\bret\b/)
  }
  const odd = await compiled('procedure H (X : Integer)', 'signal'); assert.match(odd.out, /handlers\.ads.*must be a procedure without parameters/); assert.doesNotMatch(odd.handler, /\breti\b/)
})
test('delays on the Uno: a loop of 4 cycles, 4,000 times for a millisecond', async () => {      // a loop in Ada took 19 cycles, and Blink blinked 4.75 times too slowly
  const { image } = (await compile(project('blink', ['uno']), 'uno')).r, b = image.data ?? image, w = Array.from({ length: b.length >> 1 }, (_, i) => b[2 * i] | b[2 * i + 1] << 8)
  const loops = w.flatMap((x, i) => (x & 0xffcf) === 0x9701 && w[i + 1] === 0xf7f1 ? [i] : [])      // sbiw r, 1; brne back to it
  assert.equal(loops.length, 2, 'one for each Delay_Ms of Blink'); const ldi = x => (x >> 12) === 0xe ? (x >> 4 & 0xf0) | (x & 0xf) : -1
  assert.ok(w.some(x => ldi(x) === (4000 & 0xff)) && w.some(x => ldi(x) === 4000 >> 8), 'the count is 4,000')
})
const main = (decl, code, withs = '') => `with Board;\n${withs}\nprocedure Main is\n${decl}\nbegin\n   Board.Setup;\n${code}\nend Main;\n`
const blink = (docs, tid = 'uno') => { const p = project('blink', [tid]); Object.assign(p.docs, docs); return p }
test('what programs use of the language links on every kit', async () => {
  const m = main("X : Float := 1.5 with Volatile; L : Long_Float := 1.5 with Volatile; I : Long_Long_Integer := 7 with Volatile; N : Integer := 5 with Volatile; O : Shapes.Child; function F (K : Integer) return String is (1 .. K => 'x');", "X := (X + 1.0) * X / 3.0 - X; L := L * L / 3.0; I := I * I / 3; N := F (N)'Length + Shapes.Any (O);", 'with Shapes;')
  const shapes = "package Shapes is\ntype Root is tagged record V : Integer := 1; end record;\nfunction Area (X : Root) return Integer is (X.V);\ntype Child is new Root with null record;\noverriding function Area (X : Child) return Integer is (X.V + 1);\nfunction Any (X : Root'Class) return Integer is (Area (X));\nend Shapes;\n"
  await Promise.all([['pico', 'light'], ['pico', 'light-tasking'], ['uno', 'light']].map(async ([t, r]) => { const p = blink({ 'main#body': m, 'shapes#spec': shapes }, t); assert.ok((await compile(p, t, r)).r.flash > 0) }))
})
test('without tasks the tasking runtime brings no kernel, and strings from functions get their stack', async () => {
  const text = "function F (K : Integer) return String is (1 .. K => 'x'); N : Integer := 5 with Volatile;", use = "N := F (N)'Length;", ram = async (r, decl, code, withs) => (await compile(blink({ 'main#body': main(decl, code, withs) }, 'pico'), 'pico', r)).r
  const [plain, none, real] = await Promise.all([ram('light', text, use), ram('light-tasking', text, use), ram('light-tasking', text + ' T : Ada.Real_Time.Time := Ada.Real_Time.Clock with Volatile;', use, 'with Ada.Real_Time;')])
  assert.equal(none.ram, plain.ram); assert.equal(none.tasks, false); assert.equal(real.tasks, true); assert.ok(real.ram > none.ram)
  // This package is part of the kernel, but does not start it.
  const cpus = await ram('light-tasking', text, use + ' N := Integer (System.Multiprocessors.Number_Of_CPUs);', 'with System.Multiprocessors;'); assert.equal(cpus.tasks, true); assert.ok(cpus.ram > none.ram)
})
test('images that cannot work on the board are called too large', async () => {
  const array = n => `type B is mod 256; type Arr is array (Integer range 1 .. ${n}) of B with Volatile_Components; A : Arr;`, use = 'for I in A\'Range loop A (I) := 1; end loop;'
  for (const [tid, n] of [['uno', 4000], ['pico', 300000], ['pico', 4000]]) { const { r } = await compile(blink({ 'main#body': main(array(n), use) }, tid), tid); assert.ok(r.frames[0].size >= n && r.frames[0].size < n + 100, JSON.stringify(r.frames[0])); assert.match(misfit(r, target(tid)), /start procedure needs .* bytes of stack/) }
  const tasked = (size, m) => compile(blink({ 'main#body': main(m ? array(size) : '', m ? use : 'null;', m ? '' : 'with W;'), 'w#spec': 'package W is\nend W;\n', ...(!m && { 'w#spec': `package W is\n   task T with Storage_Size => ${size + 5000};\nend W;\n`, 'w#body': `package body W is\ntask body T is\n${array(size)}\nbegin\nloop\n${use}\nend loop;\nend T;\nend W;\n` }) }, 'pico'), 'pico', 'light-tasking')
  assert.equal(misfit((await tasked(135000, false)).r, target('pico')), null); assert.match(misfit((await tasked(4000, true)).r, target('pico')), /start procedure needs 4,0\d\d bytes of stack.* 2,048/)
  assert.equal(misfit((await compile(blink({ 'main#body': main(array(200), use) }), 'uno')).r, target('uno')), null)
  const asm = n => compile(blink({ 'main#body': main('', `System.Machine_Code.Asm (".zero ${n}", Volatile => True);`, 'with System.Machine_Code;') }), 'uno'); assert.match(misfit((await asm(32300)).r, target('uno')), /of flash\. The Uno has 32,256 bytes/); await assert.rejects(asm(32700), e => e instanceof Misfit && /bytes more flash/.test(e.message))
  await assert.rejects(compile(blink({ 'data#spec': `package Data is\n${array(3000)}\nend Data;\n`, 'main#body': main('', 'for I in Data.A\'Range loop Data.A (I) := Data.B (1); end loop;', 'with Data;') }), 'uno'), e => e instanceof Misfit && /bytes more RAM/.test(e.message))
})
test('failures without a usual place become problems of the package', async () => {
  let p = blink({ 'main#body': main('X : Integer := "a";', 'null;'), 'foo#spec': 'package Foo is\n   pragma Elaborate_Body;\nend Foo;\n' }), l = await failing(p, 'uno'); assert.deepEqual([...new Set(l.filter(x => x.severity === 'error').map(x => x.doc))].sort(), ['foo#spec', 'main#body']); assert.match(l.find(x => x.doc === 'foo#spec').msg, /needs a body/)
  const pair = (a, b, f, g) => ({ [`${a}#spec`]: `package ${a} is\nfunction ${f} return Integer;\nend ${a};\n`, [`${a}#body`]: `with ${b};\npackage body ${a} is\nX : Integer := ${b}.${g};\nfunction ${f} return Integer is (X);\nend ${a};\n` })
  l = await failing(blink({ ...pair('p1', 'p2', 'F', 'G'), ...pair('p2', 'p1', 'G', 'F'), 'main#body': main('Z : Integer with Volatile;', 'Z := P1.F + P2.G;', 'with P1, P2;') }), 'uno'); assert.match(l[0].doc, /^p[12]#body$/); assert.match(l[0].msg, /p1, p2|p2, p1/)
  p = blink({ 'main#body': main('type I is interface; type A is new I with null record; X : A;', 'null;') }); l = await failing(p, 'uno'); assert.match(l[0].msg, /fault of the compiler/); assert.equal(l[0].doc, 'main#body')
})
test('Atomic objects and the heap link on every kit, Ada 2022 is on', async () => {
  const m = main("type P is access Integer; procedure Free is new Ada.Unchecked_Deallocation (Integer, P); A : P; B : Boolean := False with Atomic; I : Integer := 0 with Atomic; type T is array (1 .. 3) of Integer; V : T := [1, 2, 3];", 'A := new Integer; A.all := 1; Free (A); B := not B; I := I + 1; V (2) := @ + I;', 'with Ada.Unchecked_Deallocation;')
  await Promise.all([['pico', 'light'], ['pico', 'light-tasking'], ['uno', 'light']].map(async ([t, r]) => assert.deepEqual((await compile(blink({ 'main#body': m }, t), t, r)).r.problems, [])))
})
test('what a board does not have is said in plain words', async () => {
  await assert.rejects(compile(blink({ 'main#body': main('X : Interfaces.Unsigned_32 := 1 with Atomic;', 'X := Interfaces."+" (X, 1);', 'with Interfaces;') }), 'uno'), e => e instanceof Misfit && /Atomic/.test(e.message))
  await assert.rejects(compile(blink({ 'main#body': main('procedure Blip with Import, Convention => C, External_Name => "blip";', 'Blip;') }), 'uno'), e => /does not contain blip/.test(e.message) && e.title === 'Not available on this board')
  const [p] = await failing(blink({ 'main#body': main("type C is (Red, Green); X : C := Red with Volatile; N : Natural;", "N := X'Image'Length;") }), 'uno'); assert.equal(p.msg, 'the runtime of this board does not support this')
  assert.equal(messages('m.adb:1:1: error: "X" conflicts with declaration at a.ads:3\nm.adb:2:1: warning: not in range of type "S" defined at line 13\n').map(x => x.msg).join('|'), '"X" conflicts with declaration|not in range of type "S"')
})
test('names: umlauts, and children of one-letter packages', async () => {
  await compile(blink({ 'main#body': main("Zähler : Integer := 0 with Volatile; C : constant Character := 'ä';", 'Zähler := Character\'Pos (C) + S.Foo.Eins;', 'with S.Foo;'), 's#spec': 'package S is\nend S;\n', 's.foo#spec': 'package S.Foo is\n   Eins : constant := 1;\nend S.Foo;\n' }), 'uno')
  let p = blink({ 'main#body': main('ä : Integer := 0; B : Boolean := True;', 'ä := ä + ä + ä + B + 1;') }); assert.equal(token(p, (await failing(p, 'uno')).find(x => x.severity === 'error')), 'B')
  p = blink({ 's#spec': 'package S is\nend S;\n', 's.foo#spec': 'package S.Foo is\n   A : constant Integer := True;\nend S.Foo;\n', 'zähler#spec': 'package Zähler is\n   A : constant Integer := False;\nend Zähler;\n' }); const l = await failing(p, 'uno'); assert.deepEqual(l.map(x => token(p, x)).sort(), ['False', 'True'])
  assert.deepEqual(Object.keys(importProject({ src: { 's~foo.ads': '', 'climate-alarm.adb': '' }, boards: {} })), [docId('S.Foo', 'spec'), docId('Climate.Alarm', 'body')])
})
test('Pico pins are released from reset before they are set up', async () => {      // emulators do not notice, on the chip the LED stays dark
  for (const k of ['pico', 'pico-tasking']) { const s = new TextDecoder().decode(Object.fromEntries((await kit(k)).library.map)['/lib/rp2040-gpio.adb']); assert.match(s, /RESET_IO_BANK0 or RESET_PADS_BANK0;[^]*RESET\s+:= Reset_Now and not Wanted;[^]*Pads \(A\) := Pad;/, k) }
})
// GNAT LLVM's alias tags differ between units. If the linker compares them, Main reads the zeros from before Fill.Reset, and what Reset stores is nowhere in the image.
test('what one unit stores in an object of another is not lost by the linker', async () => {
  const { library, exec } = await kit('pico'), app = { 'fill.ads': 'package Fill is\n   type Word is mod 2 ** 32;\n   type Words is array (0 .. 3) of Word with Default_Component_Value => 0;\n   function Same (X : Word) return Word is (X);\n   procedure Reset (W : out Words; Seed : Word);\nend Fill;', 'fill.adb': 'package body Fill is\n   procedure Reset (W : out Words; Seed : Word) is\n   begin\n      for I in W\'Range loop\n         W (I) := Same (Seed) + 1;\n      end loop;\n   end Reset;\nend Fill;', 'main.adb': 'with Fill; use type Fill.Word;\nprocedure Main is\n   type Mine is mod 2 ** 16;\n   type Pair is array (0 .. 1) of Mine;\n   P : Pair := [1, 2];\n   Seen : Fill.Word := 0 with Volatile;\n   W : Fill.Words;\nbegin\n   P (Integer (Seen)) := P (1) + 1;\n   Fill.Reset (W, 16#1234_5677#);\n   Seen := W (Integer (Seen)) + Fill.Word (P (0));\n   loop\n      null;\n   end loop;\nend Main;' }
  const { image } = await build({ kit: 'pico', app, library, exec }), v = new DataView(image.buffer ?? image, image.byteOffset ?? 0, image.byteLength), words = Array.from({ length: v.byteLength >> 2 }, (_, i) => v.getUint32(4 * i, true)); assert.ok(words.includes(0x12345678))
})
