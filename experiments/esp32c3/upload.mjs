// SPDX-License-Identifier: AGPL-3.0-or-later
// Uploads an image with the IDE's own code to the ROM loader in QEMU, then runs what is in the flash.
//   QEMU=… node upload.mjs IMAGE.bin [seconds]
import fs from 'node:fs'
import os from 'node:os'
import assert from 'node:assert/strict'
import { write } from '../../src/device/esp.js'
import { Board, flashFile, run } from './qemu.mjs'

const image = new Uint8Array(fs.readFileSync(process.argv[2])), dir = fs.mkdtempSync(os.tmpdir() + '/esp-'), old = Uint8Array.from({ length: 70000 }, (_, i) => i * 13 & 255)
for (const [name, opt] of [['the USB port in the chip', { usb: true }], ['a USB-serial adapter', { usb: false }]]) for (const [what, data] of [['this image', image], ['60,000 bytes', Uint8Array.from({ length: 60000 }, (_, i) => i ? i * 31 + (i >> 8) & 255 : 0xe9)]]) {
  const flash = flashFile(dir + '/flash.bin', old), board = new Board(flash, opt), steps = [], t0 = Date.now(), r = await write(board, data, (s, at) => steps.push([s, at]))
  const now = new Uint8Array(fs.readFileSync(flash)), end = Math.ceil(data.length / 4096) * 4096
  assert.deepEqual(now.slice(0, data.length), data); assert.ok(now.slice(data.length, end).every(x => x === 0xff)); assert.deepEqual(now.slice(end, 70000), old.slice(end)); assert.ok(steps.every((s, i) => !i || s[1] >= steps[i - 1][1]))
  assert.equal(r.started, data === image, r.text); assert.deepEqual(board.resets, [2, 8])
  console.log(`ok    ${what} over ${name}: written, compared, ${r.started ? 'started' : 'not started, as it is no program'}, ${((Date.now() - t0) / 1000).toFixed(1)} s, ${steps.length} messages`)
}
const seconds = +(process.argv[3] || 5), flash = flashFile(dir + '/flash.bin', image), { serial, pins } = await run(flash, seconds)
console.log(serial.toString('latin1').trim().replace(/^/gm, '      ')); console.log(`${pins.length > 2 ? 'ok   ' : 'FAIL '} GPIO8 changed ${pins.length} times in ${seconds} s, on average every ${((pins.at(-1)?.ms - pins[2]?.ms) / (pins.length - 3)).toFixed(1)} ms`)
fs.rmSync(dir, { recursive: true }); process.exit(pins.length > 2 ? 0 : 1)
