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
const board = p => `${projects}/${p}/boards/esp32c3`, folders = { blink: [projects + '/blink/src', board('blink')], large: [projects + '/blink/src', board('blink')], basics: [here + '/../browser-compiler/src/basics', board('blink')], uart: [here + '/uart', board('blink')], two_tasks: [projects + '/two_tasks/src', board('two_tasks')] }
// The LED's period, and what the program sends after the ROM's own messages. basics blinks only if Float, heap and Atomic objects work.
// Delay_Ms adds up waits of 1 ms, each too long by up to one look at the timer. That takes long while QEMU writes its trace, so only uart,
// which waits in one piece, can tell whether the clock is right.
const want = { blink: { ms: 500, late: 0.3 }, large: { ms: 500, late: 0.3 }, basics: { ms: 250, late: 0.3 }, uart: { ms: 100, late: 0.02, says: 'Hello from Ada on the ESP32-C3\r\n' }, two_tasks: { ms: 1000, late: 0.1 } }; let bad = 0
for (const kit of ['esp32c3', 'esp32c3-tasking', 'esp32c3-embedded']) {
  const library = unpack(gunzipSync(readFileSync(`${dist}/${kit}.pack.gz`))), { exec, close } = await pool(dist, Object.fromEntries(library.map))
  for (const [name, dirs] of Object.entries(folders)) {
    if (name === 'two_tasks' && kit === 'esp32c3' || name === 'large' && kit !== 'esp32c3') continue
    const app = {}; for (const d of dirs) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] = readFileSync(`${d}/${f}`)
    // Almost all that the ROM can load, and the program looks at its end
    if (name === 'large') { app['bulk.ads'] = 'package Bulk is\n   type Bytes is array (1 .. 280_000) of Natural range 0 .. 255 with Component_Size => 8;\n   B : Bytes := [1 .. 279_999 => 3, 280_000 => 7] with Volatile;\nend Bulk;\n'; app['main.adb'] = String(app['main.adb']).replace(/^with /m, 'with Bulk;\nwith ').replace(/\bbegin\b/, 'begin\n   if Bulk.B (280_000) /= 7 then\n      raise Program_Error;\n   end if;\n') }
    let r; try { r = await build({ kit, app, library, exec }) } catch (e) { bad++; console.log(`FAIL  ${kit} ${name}: ${e.problems ? JSON.stringify(e.problems) : e.message.slice(0, 1500)}`); continue }
    if (keep) { mkdirSync(keep, { recursive: true }); writeFileSync(`${keep}/${kit}-${name}.bin`, r.image); writeFileSync(`${keep}/${kit}-${name}.elf`, r.elf) }
    const { serial, pins: writes } = await run(flashFile(tmp + '/flash.bin', r.image), 6), pins = writes.filter((p, i) => p.on !== writes[i - 1]?.on), text = serial.toString('latin1'), { ms, late, says } = want[name], on = pins.slice(2), mean = k => (on.at(-1)?.[k] - on[0]?.[k]) / (on.length - 1), each = mean('ms'), real = mean('real')
    const ok = each > 0.99 * ms && each < (1 + late) * ms && real > 0.9 * ms && real < 1.5 * ms && pins.length > 0.9 * 6000 / ms - 2 && /entry 0x4038[0-9a-f]{4}/.test(text) && (!says || text.includes(says)) && (text.match(/rst:0x/g) || []).length === 1
    if (!ok) { bad++; console.log(text, r.problems) }
    console.log(`${ok ? 'ok   ' : 'FAIL '} ${kit} ${name}: LED changed ${pins.length} times in 6 s, every ${each.toFixed(1)} ms by the chip's timer (${real.toFixed(0)} ms here)${says ? `, sent "${says.trim()}"` : ''}; image ${r.flash} bytes, RAM ${r.ram}; ${r.units} units, compile ${(r.times.compile / 1000).toFixed(1)} s, bind ${(r.times.bind / 1000).toFixed(1)} s, link ${(r.times.link / 1000).toFixed(1)} s, memory ${Math.round(r.memory / 1048576)} MB`)
  }
  await close()
}
rmSync(tmp, { recursive: true }); process.exit(bad ? 1 : 0)
