// SPDX-License-Identifier: AGPL-3.0-or-later
// Build every program with the WebAssembly compiler (in Node) and run it in an emulator, next to what the native compilers made of it.
//   WORK=... node check.mjs ../../compiler [PROGRAM-BOARD ...]
//   two_tasks-pico and basics-pico_tasking use the tasking runtime. basics blinks only if its results are right.      WORK: folder of ../native-compiler/setup.sh, after check.sh
import { readFileSync, writeFileSync, readdirSync, mkdirSync, existsSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { gunzipSync } from 'node:zlib'
import { build } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'
import { pool } from './node-pool.mjs'

const [dist, ...only] = process.argv.slice(2), W = process.env.WORK, S = W + '/ada-machine/ada-machine-spikes', here = new URL('.', import.meta.url).pathname
const all = ['blink-pico', 'climate_station-pico', 'spike-pico', 'two_tasks-pico', 'basics-pico', 'basics-pico_tasking', 'basics-pico_embedded', 'basics-uno', 'blink-uno', 'climate_station-uno', 'spike-uno-spi', 'spike-uno-i2c'].filter(n => !only.length || only.includes(n))
const folders = n => {
  const [prog, b, bus] = n.split('-'), board = b.split('_')[0]
  if (prog === 'basics') return [`${here}src/basics`, `${here}../../data/projects/blink/boards/${board}`]
  if (prog !== 'spike') return [`${here}../../data/projects/${prog}/src`, `${here}../../data/projects/${prog}/boards/${board}`]
  return (board === 'pico' ? ['spike1_pico/src', 'spike1_pico/test_on', 'test_support/common', 'test_support/halt_cortex_m'] : ['spike2_avr/src', 'spike2_avr/src/' + bus, 'spike2_avr/test_on', 'test_support/common', 'test_support/halt_avr']).map(d => S + '/' + d)
}
const sh = (cmd, ...a) => { const r = spawnSync(cmd, a, { env: { ...process.env, LED_TIMES: '1' }, encoding: 'utf8', maxBuffer: 1e8 }); const out = (r.stdout || '') + (r.stderr || ''), early = /used while held in reset.*/.exec(out); if (early) { bad++; console.log(`FAIL  peripherals ${early[0]}`) } return { rc: r.status, out } }
let bad = 0
const kitOf = n => n === 'two_tasks-pico' ? 'pico-tasking' : n.split('-')[1].replace('_', '-')
for (const kit of ['pico', 'pico-tasking', 'pico-embedded', 'uno']) {
  const board = kit.split('-')[0], mine = all.filter(n => kitOf(n) === kit); if (!mine.length) continue
  const library = unpack(gunzipSync(readFileSync(`${dist}/${kit}.pack.gz`))), { exec, close } = await pool(dist, Object.fromEntries(library.map))
  for (const n of mine) {
    const [prog, , bus] = n.split('-'), app = {}, o = `${W}/out/${n}-wasm`; mkdirSync(o, { recursive: true })
    for (const d of folders(n)) for (const f of readdirSync(d)) if (/\.ad[sb]$/.test(f)) app[f] ??= readFileSync(d + '/' + f)
    // The start code of the runtime enables interrupts, and a unit of the older one for that is gone.
    if (prog === 'spike' && board === 'uno') app['avr_board.adb'] = Buffer.from(app['avr_board.adb'].toString().replace('with System.GCC_Builtins;', '').replace('System.GCC_Builtins.Sei;', 'null;'))
    let r; try { r = await build({ kit, app, library, exec }) } catch (e) { bad++; console.log(`FAIL  ${n}: ${e.tool}: ${(e.problems ? JSON.stringify(e.problems) : e.message).slice(0, 1500)}`); continue }
    writeFileSync(o + '/main.elf', r.elf); writeFileSync(`${o}/${r.name}`, r.file); const flash = o + '/flash.elf'
    // simavr loads .text and .data of an ELF file and leaves out the constants. So it gets what is in the flash as .text.
    if (board === 'uno') { const c = sh(W + '/tc/avr/bin/avr-objcopy', '-I', 'ihex', '-O', 'elf32-avr', '--rename-section', '.sec1=.text,contents,alloc,load,readonly,code', `${o}/${r.name}`, flash); if (c.rc) throw new Error(c.out) }
    const serial = (id, s) => { const f = `${o}/${id}.bin`, x = board === 'pico' ? sh('node', here + '../native-compiler/run-pico.mjs', o + '/main.elf', f, id, String(s)) : sh(S + '/sim/avr/avr_harness', '--bus', bus || 'i2c', '--chip-id', id, '--out', f, flash); return { f, log: x.out } }
    let ok = true, say
    if (prog === 'spike') { say = 'test program: ' + [['0x60', 'PASS'], ['0x58', 'FAIL INIT-WRONG_CHIP_ID']].map(([id, want]) => { const c = sh('python3', S + '/sim/rp2040/check_capture.py', serial(id, 10).f, want); if (c.rc) ok = false; return `chip ${id} ${c.rc ? 'WRONG' : 'as expected'}` }).join(', ') }
    else if (['blink', 'two_tasks', 'basics'].includes(prog)) { const x = board === 'pico' ? serial('0x60', 5).log : sh(W + '/uno-led', flash, '5').out, c = +(/(\d+) LED/.exec(x)?.[1] || 0); ok = c >= 3; say = `LED changed ${c} times in 5 s`
      if (n === 'blink-uno') { const on = +(/on for ([\d.]+) ms/.exec(x)?.[1] || 0); ok &&= Math.abs(on - 500) < 5; say += `, on for ${on} ms` }
      if (prog === 'two_tasks') {                     // the counting task advances once a second, which the blinking task shows
        const at = /LED at (.*)/.exec(x)[1].split(' ').slice(-4), gaps = at.slice(1).map((t, i) => t - at[i]); ok = gaps.length === 3 && gaps.every(g => Math.abs(g - 1) < 0.05); say = `LED changes ${gaps.map(g => g.toFixed(2)).join(', ')} s apart` } }
    else { const a = readFileSync(serial('0x60', 5).f), b = readFileSync(`${W}/out/${n}-gcc-gcc/serial.bin`), k = Math.min(a.length, b.length); ok = k >= 14 && a.subarray(0, k).equals(b.subarray(0, k)); say = `first ${k} bytes sent ${ok ? 'the same as' : 'DIFFER from'} the GCC build` }
    const native = existsSync(`${W}/${n}-llvm-small.txt`) && /flash (\d+) bytes, RAM (\d+)/.exec(readFileSync(`${W}/${n}-llvm-small.txt`, 'utf8')), t = x => (x / 1000).toFixed(1)
    if (!ok) bad++
    console.log(`${ok ? 'ok   ' : 'FAIL '} ${n}: ${say}; flash ${r.flash}, RAM ${r.ram}${native ? ` (native ${native[1]}, ${native[2]})` : ''}; ${r.units} units, compile ${t(r.times.compile)} s, bind ${t(r.times.bind)} s, link ${t(r.times.link)} s, memory ${Math.round(r.memory / 1048576)} MB`)
  }
  await close()
}
process.exitCode = bad ? 1 : 0
