// SPDX-License-Identifier: AGPL-3.0-or-later
// Builds programs for the ESP32-C3 with the compiler of the IDE, in Node, and runs them in Espressif's QEMU from the real boot ROM.
//   QEMU=… node check.mjs [COMPILER_FOLDER] [KEEP_FOLDER]
import { readFileSync, writeFileSync, readdirSync, mkdtempSync, mkdirSync, rmSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { tmpdir } from 'node:os'
import { build } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { pool } from '../browser-compiler/node-pool.mjs'
import { flashFile, run } from './qemu.mjs'

const here = import.meta.dirname, [dist = here + '/../../compiler', keep] = process.argv.slice(2), tmp = mkdtempSync(tmpdir() + '/check-'), projects = here + '/../../data/projects'
const library = unpack(gunzipSync(readFileSync(dist + '/esp32c3.pack.gz'))), { exec, close } = await pool(dist, Object.fromEntries(library.map)); let bad = 0
const board = projects + '/blink/boards/esp32c3', folders = { blink: [projects + '/blink/src', board], basics: [here + '/../browser-compiler/src/basics', board], uart: [here + '/uart', board] }
// The LED's period, and what the program sends after the ROM's own messages. basics blinks only if Float, heap and Atomic objects work.
// Delay_Ms adds up waits of 1 ms, each too long by up to one look at the timer. That takes long while QEMU writes its trace, so only uart,
// which waits in one piece, can tell whether the clock is right.
const want = { blink: { ms: 500, late: 0.3 }, basics: { ms: 250, late: 0.3 }, uart: { ms: 100, late: 0.02, says: 'Hello from Ada on the ESP32-C3\r\n' } }
for (const [name, dirs] of Object.entries(folders)) {
  const app = {}; for (const d of dirs) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] = readFileSync(`${d}/${f}`)
  let r; try { r = await build({ kit: 'esp32c3', app, library, exec }) } catch (e) { bad++; console.log(`FAIL  ${name}: ${e.problems ? JSON.stringify(e.problems) : e.message.slice(0, 1500)}`); continue }
  if (keep) { mkdirSync(keep, { recursive: true }); writeFileSync(`${keep}/${name}.bin`, r.image); writeFileSync(`${keep}/${name}.elf`, r.elf) }
  const { serial, pins } = await run(flashFile(tmp + '/flash.bin', r.image), 6), text = serial.toString('latin1'), { ms, late, says } = want[name], on = pins.slice(2), mean = k => (on.at(-1)?.[k] - on[0]?.[k]) / (on.length - 1), each = mean('ms'), real = mean('real')
  const ok = pins.length >= 6 && each > 0.99 * ms && each < (1 + late) * ms && real > 0.9 * ms && real < 1.5 * ms && pins.every((p, i) => p.on === !(i % 2)) && /entry 0x40380100/.test(text) && (!says || text.includes(says)) && (text.match(/rst:0x/g) || []).length === 1
  if (!ok) { bad++; console.log(text, r.problems) }
  console.log(`${ok ? 'ok   ' : 'FAIL '} ${name}: LED changed ${pins.length} times in 6 s, every ${each.toFixed(1)} ms by the chip's timer (${real.toFixed(0)} ms here)${says ? `, sent "${says.trim()}"` : ''}; image ${r.flash} bytes, RAM ${r.ram}; ${r.units} units, compile ${(r.times.compile / 1000).toFixed(1)} s, bind ${(r.times.bind / 1000).toFixed(1)} s, link ${(r.times.link / 1000).toFixed(1)} s, memory ${Math.round(r.memory / 1048576)} MB`)
}
await close(); rmSync(tmp, { recursive: true }); process.exit(bad ? 1 : 0)
