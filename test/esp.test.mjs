// SPDX-License-Identifier: AGPL-3.0-or-later
import test, { before } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { createHash } from 'node:crypto'
import { gunzipSync } from 'node:zlib'
import { fileURLToPath } from 'node:url'
import { project } from './helpers.mjs'
import { FakeEsp, md5 } from './fake-esp.js'
import { load } from '../src/core/ada.js'
import { write, UploadError } from '../src/device/esp.js'
import { build } from '../src/compiler/driver.js'
import { unpack } from '../src/compiler/tools.js'
import { program, misfit } from '../src/platform/program.js'
import { target } from '../src/platform/targets.js'
import { pool } from '../experiments/browser-compiler/node-pool.mjs'

const hash = (n, d) => createHash(n).update(d).digest('hex'), bytes = n => Uint8Array.from({ length: n }, (_, i) => i ? i * 167 + (i >> 8) & 255 : 0xe9)
let esp; before(async () => { esp = await load('esp') })
/** An ELF file with these sections: [address, bytes, more]. more: { reserved: true } has no bytes in the file, { other: true } takes no memory. */
function elf(entry, parts, machine = 243) {
  const at = 52 + 40 * parts.length, b = new Uint8Array(at + parts.reduce((s, x) => s + x[1].length, 0)), v = new DataView(b.buffer); let p = at
  b.set([0x7f, 0x45, 0x4c, 0x46, 1, 1, 1]); v.setUint16(16, 2, true); v.setUint16(18, machine, true); v.setUint32(24, entry, true); v.setUint32(32, 52, true); v.setUint16(46, 40, true); v.setUint16(48, parts.length, true)
  parts.forEach(([a, d, { reserved, other } = {}], i) => { const h = 52 + 40 * i; [0, reserved ? 8 : 1, other ? 0 : 2, a, p, d.length].forEach((x, k) => v.setUint32(h + 4 * k, x, true)); b.set(d, p); p += d.length }); return b
}
const image = e => { const r = esp.exchange('image', null, e); return { ...r.value, b: r.data } }

test('an image has the header, checksum and hash the boot ROM looks for', () => {
  for (const n of [4, 16, 100, 1021, 5000]) {
    const { b } = image(elf(0x40380100, [[0x40380100, bytes(n)], [0x3fc80000, bytes(256), { reserved: true }], [0x3fc90000, bytes(12)], [0, bytes(9), { other: true }]])), v = new DataView(b.buffer, b.byteOffset, b.length); let at = 24, sum = 0xef
    assert.equal(b[0], 0xe9); assert.equal(b[1], 2); assert.equal(v.getUint32(4, true), 0x40380100); assert.equal(v.getUint16(12, true), 5); assert.equal(b[23], 1)
    for (let i = 0; i < 2; i++) { const size = v.getUint32(at + 4, true); assert.equal(size % 4, 0); for (const x of b.slice(at + 8, at + 8 + size)) sum ^= x; at += 8 + size }
    const end = (at | 15) + 1; assert.equal(b[end - 1], sum); assert.equal(b.length, end + 32); assert.equal(Buffer.from(b.slice(end)).toString('hex'), hash('sha256', b.slice(0, end)))
  }
})
test('what cannot be an ESP32-C3 program gets no image', () => {
  for (const [e, re] of [[bytes(200), /ELF|program/i], [elf(0x40380100, [[0x40380100, bytes(8)]], 40), /./], [elf(0x42000000, [[0x42000000, bytes(8)]]), /./]]) assert.throws(() => image(e), re)
})
test('parts up to the memory the boot ROM uses are taken, not beyond', () => {
  const limit = 0x4ae00
  for (const base of [0x40380000, 0x3fc80000]) { for (const [at, n] of [[0, limit], [limit - 4, 4]]) image(elf(0x40380000, [[base + at, bytes(n)]])); for (const [at, n] of [[0, limit + 4], [limit - 4, 8], [limit, 4], [-4, 8]]) assert.throws(() => image(elf(0x40380000, [[base + at, bytes(n)]])), /outside the RAM/) }
})
test('an ELF file may be larger than the stack of the module', () => {
  const e = elf(0x40380100, [[0x40380100, bytes(5000)]]), large = new Uint8Array(3e6); large.set(e); assert.deepEqual(image(large).b, image(e).b)
  const all = image(elf(0x40380100, Array.from({ length: 5 }, () => [0x40380000, bytes(262144)]))).b; assert.equal(hash('sha256', all.subarray(0, -32)), Buffer.from(all.subarray(-32)).toString('hex')); assert.ok(all.length > 5 * 262144)
})
test('an ELF file that is far too large is refused and leaves no memory behind', () => {
  const huge = new Uint8Array(2 ** 27 + 1), size = () => { assert.throws(() => image(huge), { name: 'CONSTRAINT_ERROR', message: /too large/ }); return esp.x.memory.buffer.byteLength }
  const first = size(); assert.equal(size(), first)
})
test('an ELF file that is cut off or contradicts itself is refused', () => {
  const e = elf(0x40380100, [[0x40380100, bytes(500)]]), change = (at, x) => { const b = e.slice(); new DataView(b.buffer).setUint32(at, x, true); return b }
  for (const b of [e.slice(0, 80), e.slice(0, -1), change(32, 0xfffffffc), change(32, 0x7fffffff), change(68, 0xffffffff), change(68, 93)]) assert.throws(() => image(b), { name: 'CONSTRAINT_ERROR', message: /cut off or contradicts itself/ })
})
test('upload: written, compared and started, over the port in the chip and over an adapter', async () => {
  assert.equal(md5(bytes(1000)), hash('md5', bytes(1000)))
  for (const usb of [true, false]) for (const n of [592, 4096, 4097, 20000]) {
    const board = new FakeEsp(null, { usb }), d = bytes(n), seen = [], r = await write(board, d, (s, at) => seen.push([s, at])), end = Math.ceil(n / 4096) * 4096
    assert.deepEqual(board.flash.slice(0, n), d); assert.ok(board.flash.slice(n, end).every(x => x === 255)); assert.ok(board.flash.slice(end).every(x => x === 7), 'nothing behind it is erased'); assert.deepEqual(r, { started: true, text: null })
    assert.equal(board.opened, 0); assert.equal(board.speed, 115200); assert.deepEqual([...new Set(seen.map(s => s[0]))].slice(0, 2), ['Connect', 'Erase']); assert.ok(seen.every((s, i) => !i || s[1] >= seen[i - 1][1])); assert.equal(seen.at(-1)[1], 1); assert.deepEqual(board.lines.at(-1), [false, false])
  }
})
const fails = async (trouble, title, text) => { const b = new FakeEsp(trouble), d = bytes(9000); await assert.rejects(write(b, d), e => e instanceof UploadError && title.test(e.title) && text.test(e.message) || assert.fail(`${e.title}: ${e.message}`)); assert.equal(b.opened, 0); return b }
const untouched = b => b.flash.every(x => x === 7)
test('nothing is written to a chip that is another one, locked, or silent', async () => {
  assert.ok(untouched(await fails('chip', /not an ESP32-C3/, /ESP32-S3.*Nothing was written/))); assert.ok(untouched(await fails('locked', /locked/, /Nothing was written/)))
  assert.ok(untouched(await fails('silent', /does not answer/, /Hold BOOT/))); assert.ok(untouched(await fails('busy', /No access/, /Another program/)))
})
test('a board that keeps its program is started again, and the reason stays readable if its port is gone', async () => {
  for (const usb of [true, false]) for (const [trouble, why] of [['chip', /ESP32-S3.*Press RESET/], ['locked', /locked.*Press RESET/]]) { const b = new FakeEsp(trouble, { usb }); await assert.rejects(write(b, bytes(9000)), e => e instanceof UploadError && e.unfit && why.test(`${e.title}: ${e.message}`)); assert.equal(b.mode, 'program', `${trouble}, ${usb}`); assert.deepEqual(b.lines.at(-1), [false, false]); assert.equal(b.opened, 0) }
  const b = new FakeEsp('chip'), answer = b.answer.bind(b); b.answer = (op, ...x) => { answer(op, ...x); if (op === 0x14) b.connected = false }; await assert.rejects(write(b, bytes(9000)), e => e instanceof UploadError && /not an ESP32-C3/.test(e.title))
  const mute = new FakeEsp(), say = mute.answer.bind(mute); mute.answer = (op, ...x) => { if (op !== 0x0b) say(op, ...x) }; await assert.rejects(write(mute, bytes(9000)), e => !e.unfit && /stopped/.test(e.title) && /Press RESET/.test(e.message)); assert.equal(mute.mode, 'program'); assert.ok(untouched(mute))
  assert.equal((await fails('damaged', /not arrive intact/, /worn out\.$/)).mode, 'loader', 'nothing is left to start')
})
test('a broken upload leaves no program that could start half', async () => {
  let b = await fails('unplugged', /stopped/, /does not answer any more/); assert.ok(b.flash.slice(0, 4096).every(x => x === 255))
  b = await fails('damaged', /not arrive intact/, /Try again/); assert.ok(b.flash.slice(0, 4096).every(x => x === 255))
})
test('a first sector that is not found to be right is erased again', async () => {
  const stops = async (answers, re) => {                                            // without a clock: silence is as long as Ada wants to wait
    const b = new FakeEsp(), answer = b.answer.bind(b); b.answer = (op, ...x) => answers(op, () => answer(op, ...x), () => answer(op, [], 9)); let got = []; b.out = { enqueue: x => got.push(...x) }
    let r = esp.exchange('start', { usb: true }, bytes(1000)); while (r.value.state === 'go') { for (const l of r.value.lines ?? []) await b.setSignals({ dataTerminalReady: l.dtr, requestToSend: l.rts }); r.data.forEach(x => b.take(x)); r = esp.exchange('next', { ms: got.length ? 1 : r.value.wait, gone: false }, Uint8Array.from(got.splice(0))) }
    assert.equal(r.value.state, 'failed'); assert.match(`${r.value.title}: ${r.value.text}`, re); return b.flash.slice(0, 4096)
  }
  const b = new FakeEsp('damaged'); await assert.rejects(write(b, bytes(1000)), e => /not arrive intact/.test(e.title) && /worn out\.$/.test(e.message)); assert.ok(b.flash.slice(0, 4096).every(x => x === 255), 'damaged')
  for (const op of [3, 0x13]) { const at = op === 3 ? 'Write' : 'Compare'
    assert.ok((await stops((o, go, refuse) => o === op ? refuse() : go(), new RegExp(`stopped: At "${at}": the flash memory could not be read`))).every(x => x === 255), `${at} refused`)
    assert.ok((await stops((o, go) => o === op || go(), new RegExp(`stopped: At "${at}": the board does not answer any more`))).every(x => x === 255), `${at} without an answer`) }
  let mute = false; await stops((o, go) => { mute ||= o === 0x13; mute || go() }, /At "Compare": the board does not answer any more/)                         // nor to the erasing
})
test('a damaged block is sent again; silence after the restart is said', async () => {
  const b = new FakeEsp('noisy'); await write(b, bytes(9000)); assert.deepEqual(b.flash.slice(0, 9000), bytes(9000)); assert.ok(b.noise > 1)
  const r = await write(new FakeEsp('quiet'), bytes(600)); assert.equal(r.started, false); assert.match(r.text, /Press RESET/)
})
test('a new upload does not begin with the progress of one that was given up', () => {
  const first = () => esp.exchange('start', { usb: true }, bytes(600)).value; let r = first(); assert.deepEqual([r.step, r.at], ['Connect', 0.05])
  const answer = (op, data = []) => { r = esp.exchange('next', { ms: 1 }, Uint8Array.from([0xc0, 1, op, data.length + 4, 0, 0, 0, 0, 0, ...data, 0, 0, 0, 0, 0xc0])).value }
  answer(8); answer(0x14, [...Array(12).fill(0), 5, ...Array(7).fill(0)]); for (let i = 0; i < 6; i++) answer(9); answer(0x0d); answer(0x0b); answer(2); answer(2); answer(3); assert.equal(r.step, 'Compare')
  r = first(); assert.deepEqual([r.step, r.at], ['Connect', 0.05])
})
test('Blink compiles to an image the loader takes, and too much RAM is said', async () => {
  const dir = fileURLToPath(new URL('../compiler', import.meta.url)), library = unpack(gunzipSync(fs.readFileSync(dir + '/esp32c3.pack.gz'))), { exec, close } = await pool(dir, Object.fromEntries(library.map), 2)
  try {
    const p = project('blink', ['esp32c3']), t = target('esp32c3'), make = () => build({ kit: 'esp32c3', ...program(p, 'esp32c3'), library, exec }), r = await make()
    assert.deepEqual(r.problems, []); assert.equal(r.name, 'main.bin'); assert.ok(r.flash > 2000 && r.flash < 4000 && r.ram > 6000 && r.ram < 12000); assert.equal(misfit(r, t), null)
    const b = new FakeEsp(); assert.equal((await write(b, r.file)).started, true); assert.deepEqual(b.flash.slice(0, r.file.length), r.file)
    // More than 256 KB, up to the limit of the linker script
    const main = p.docs['main#body']; p.docs['main#body'] = 'with System.Machine_Code;\nprocedure Main is\nbegin\n   System.Machine_Code.Asm (".zero 290000", Volatile => True);\nend Main;\n'; const big = await make(); assert.ok(big.file.length > 290000); p.docs['main#body'] = main
    p.docs['data#spec'] = 'package Data is\n   type B is mod 256;\n   type T is array (1 .. 500_000) of B with Volatile_Components;\n   A : T;\nend Data;\n'; p.docs['main#body'] = 'with Data; use Data;\nprocedure Main is\nbegin\n   for I in A\'Range loop\n      A (I) := 1;\n   end loop;\nend Main;\n'
    await assert.rejects(make(), e => e.title === 'Too large' && /more RAM/.test(e.message))
    // Fits into the RAM, but not into the part of it that the ROM can load into
    p.docs['main#body'] = 'with System.Machine_Code;\nprocedure Main is\nbegin\n   System.Machine_Code.Asm (".zero 306000", Volatile => True);\nend Main;\n'; await assert.rejects(make(), e => e.title === 'Too large' && /than the board can load/.test(e.message))
  } finally { await close() }
})
