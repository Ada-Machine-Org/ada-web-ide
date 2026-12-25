// SPDX-License-Identifier: AGPL-3.0-or-later
// Collect what a board's programs are built from into one file: runtime, crates, linker scripts, C libraries.
//   WORK=... node pack.mjs BOARD COMPILER_FOLDER OUT.pack.gz
// The runtime is compiled here, by the WebAssembly compiler itself. WORK is the folder of ../native-compiler/setup.sh, after check.sh.
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdtempSync, rmSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { gzipSync } from 'node:zlib'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { BOARDS, compileArgs } from './web/driver.js'
import { pool } from './node-pool.mjs'

const [board, tools, target] = process.argv.slice(2), W = process.env.WORK, A = W + '/ada-machine/ada-machine-spikes', b = BOARDS[board], pico = board === 'pico'
const sources = d => existsSync(d) ? readdirSync(d).filter(f => /\.ad[sb]$/.test(f)).map(f => [f, join(d, f)]) : []
const files = {}, put = (dir, list) => { for (const [f, p] of list) files[`${dir}/${f}`] ??= readFileSync(p) }
let rts
if (pico) { const c = W + '/alire/cache/builds', l = readdirSync(c).find(x => x.startsWith('light_rp2040')); rts = join(c, l, readdirSync(join(c, l))[0]); put('/rts', [...sources(rts + '/gnat_user'), ...sources(rts + '/gnat')]) }
else { rts = A + '/avrada_rts'; put('/rts', [...sources(rts + '/gnat'), ...sources(rts + '/config'), ['gnat.adc', rts + '/gnat.adc']]) }
const own = new Set(Object.keys(files))
put('/lib', sources(A + (pico ? '/spike1_pico_board/config' : '/spike2_avr/config')))
for (const c of [...(pico ? ['rp2040_hal', 'rp2040_pac'] : ['atmega328p_hal', 'atmega328p_pac']), 'machine', 'machine_blocking', 'machine_async', 'machine_regmap', 'bme280']) put('/lib', [...sources(`${A}/${c}/src`), ...sources(`${A}/${c}/config`)])

// C libraries, startup code and scripts, as the native experiment uses them
const native = `${W}/out/blink-${board}-llvm-small`, strip = p => { const t = mkdtempSync(tmpdir() + '/pack-'); execFileSync(`${W}/tc/${pico ? 'arm/bin/arm-eabi' : 'avr/bin/avr'}-objcopy`, ['-g', p, t + '/x']); const r = readFileSync(t + '/x'); rmSync(t, { recursive: true }); return r }
const gnu = (...a) => execFileSync(`${W}/tc/${pico ? 'arm/bin/arm-eabi' : 'avr/bin/avr'}-gcc`, [...(pico ? ['-mcpu=cortex-m0plus', '-mthumb'] : ['-mmcu=atmega328p']), ...a], { encoding: 'utf8' }).trim()
for (const p of [...b.start, ...b.libs]) {
  const f = p.split('/').pop(), here = `${native}/${f}`
  files[p] = strip(existsSync(here) ? here : f === 'libgcc.a' ? gnu('-print-libgcc-file-name') : gnu('-print-file-name=' + f))
}
if (pico) { files['/ld/common-ROM.ld'] = readFileSync(rts + '/ld/common-ROM.ld'); files['/ld/memory-map.ld'] = readFileSync(rts + '/ld/flash-2/memory-map.ld') } else files['/ld/avr5.ld'] = readFileSync(native + '/avr5.ld')

// The runtime library
const { exec, close } = await pool(tools, files), units = [...own].filter(f => /\.adb$/.test(f) || (f.endsWith('.ads') && !own.has(f.slice(0, -1) + 'b'))), t0 = Date.now()
const tmp = mkdtempSync(tmpdir() + '/pack-'), made = []
await Promise.all(units.map(async f => {
  const n = f.slice(5, -4), r = await exec('gnat1', compileArgs(b, [...b.rtsFlags, '-gnatg', '-gnatyN', '-gnatws'], f), {}, [`/${n}.ali`, `/${n}.bc`])
  if (r.code) { if (!/subunit/.test(r.out)) console.log(`not compiled: ${f}: ${(r.trap || r.out).split('\n')[0]}`); return }
  files[`/rts/${n}.ali`] = r.files[`/${n}.ali`]; writeFileSync(`${tmp}/${n}.bc`, r.files[`/${n}.bc`]); made.push(`${n}.bc`)
}))
execFileSync(W + '/tc/llvm/bin/llvm-ar', ['rcsD', 'libgnat.a', ...made.sort()], { cwd: tmp }); files['/ld/libgnat.a'] = readFileSync(tmp + '/libgnat.a'); rmSync(tmp, { recursive: true }); await close()
console.log(`${board}: ${made.length} of ${units.length} runtime units compiled in ${((Date.now() - t0) / 1000).toFixed(1)} s`)

// Pack: length of the index, index as JSON, contents
const names = Object.keys(files).sort(), index = Buffer.from(JSON.stringify(names.map(n => [n, files[n].length]))), len = Buffer.alloc(4); len.writeUInt32LE(index.length)
const all = Buffer.concat([len, index, ...names.map(n => files[n])]), gz = gzipSync(all, { level: 9 }); writeFileSync(target, gz)
console.log(`${target}: ${names.length} files, ${(all.length / 1e6).toFixed(1)} MB, ${(gz.length / 1e6).toFixed(2)} MB compressed`)
