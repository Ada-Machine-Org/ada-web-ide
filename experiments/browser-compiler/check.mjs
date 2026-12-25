// SPDX-License-Identifier: AGPL-3.0-or-later
// Build every program with the WebAssembly compiler (in Node) and run it in an emulator, next to what the native compilers made of it.
//   WORK=... node check.mjs DIST [PROGRAM-BOARD ...]      WORK: folder of ../native-compiler/setup.sh, after check.sh
import { readFileSync, writeFileSync, readdirSync, mkdirSync, existsSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { gunzipSync } from 'node:zlib'
import { build } from './web/driver.js'
import { unpack } from './web/tools.js'
import { pool } from './node-pool.mjs'

const [dist, ...only] = process.argv.slice(2), W = process.env.WORK, S = W + '/ada-machine/ada-machine-spikes', here = new URL('.', import.meta.url).pathname
const all = ['blink-pico', 'climate_station-pico', 'spike-pico', 'blink-uno', 'climate_station-uno', 'spike-uno-spi', 'spike-uno-i2c'].filter(n => !only.length || only.includes(n))
const folders = n => {
  const [prog, board, bus] = n.split('-')
  if (prog !== 'spike') return [`${here}../../data/projects/${prog}/src`, `${here}../../data/projects/${prog}/boards/${board}`]
  return (board === 'pico' ? ['spike1_pico/src', 'spike1_pico/test_on', 'test_support/common', 'test_support/halt_cortex_m'] : ['spike2_avr/src', 'spike2_avr/src/' + bus, 'spike2_avr/test_on', 'test_support/common', 'test_support/halt_avr']).map(d => S + '/' + d)
}
const sh = (cmd, ...a) => { const r = spawnSync(cmd, a, { encoding: 'utf8', maxBuffer: 1e8 }); return { rc: r.status, out: (r.stdout || '') + (r.stderr || '') } }
let bad = 0
for (const board of ['pico', 'uno']) {
  const mine = all.filter(n => n.split('-')[1] === board); if (!mine.length) continue
  const library = unpack(gunzipSync(readFileSync(`${dist}/${board}.pack.gz`))), { exec, close } = await pool(dist, Object.fromEntries(library.map))
  for (const n of mine) {
    const [prog, , bus] = n.split('-'), app = {}, o = `${W}/out/${n}-wasm`; mkdirSync(o, { recursive: true })
    for (const d of folders(n)) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] ??= readFileSync(d + '/' + f)
    let r; try { r = await build({ board, app, library, exec }) } catch (e) { bad++; console.log(`FAIL  ${n}: ${e.tool}: ${e.message.slice(0, 1500)}`); continue }
    writeFileSync(o + '/main.elf', r.elf); writeFileSync(`${o}/${r.name}`, r.file)
    const serial = (id, s) => { const f = `${o}/${id}.bin`, x = board === 'pico' ? sh('node', here + '../native-compiler/run-pico.mjs', o + '/main.elf', f, id, String(s)) : sh(S + '/sim/avr/avr_harness', '--bus', bus || 'i2c', '--chip-id', id, '--out', f, o + '/main.elf'); return { f, log: x.out } }
    let ok = true, say
    if (prog === 'spike') { say = 'test program: ' + [['0x60', 'PASS'], ['0x58', 'FAIL INIT-WRONG_CHIP_ID']].map(([id, want]) => { const c = sh('python3', S + '/sim/rp2040/check_capture.py', serial(id, 10).f, want); if (c.rc) ok = false; return `chip ${id} ${c.rc ? 'WRONG' : 'as expected'}` }).join(', ') }
    else if (prog === 'blink') { const x = board === 'pico' ? serial('0x60', 5).log : sh(W + '/uno-led', o + '/main.elf', '5').out, c = +(/(\d+) LED/.exec(x)?.[1] || 0); ok = c >= 3; say = `LED changed ${c} times in 5 s` }
    else { const a = readFileSync(serial('0x60', 5).f), b = readFileSync(`${W}/out/${n}-gcc-gcc/serial.bin`), k = Math.min(a.length, b.length); ok = k >= 14 && a.subarray(0, k).equals(b.subarray(0, k)); say = `first ${k} bytes sent ${ok ? 'the same as' : 'DIFFER from'} the GCC build` }
    const native = existsSync(`${W}/${n}-llvm-small.txt`) && /flash (\d+) bytes, RAM (\d+)/.exec(readFileSync(`${W}/${n}-llvm-small.txt`, 'utf8')), t = x => (x / 1000).toFixed(1)
    if (!ok) bad++
    console.log(`${ok ? 'ok   ' : 'FAIL '} ${n}: ${say}; flash ${r.flash}, RAM ${r.ram}${native ? ` (native ${native[1]}, ${native[2]})` : ''}; ${r.units} units, compile ${t(r.times.compile)} s, bind ${t(r.times.bind)} s, link ${t(r.times.link)} s, memory ${Math.round(r.memory / 1048576)} MB`)
  }
  await close()
}
process.exitCode = bad ? 1 : 0
