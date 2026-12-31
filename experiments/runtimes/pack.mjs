// SPDX-License-Identifier: AGPL-3.0-or-later
// Collects what the programs of a kit are built from into one file: a runtime of ada-machine, its linker scripts, and the crates for the board.
//   WORK=... node pack.mjs KIT COMPILER_FOLDER OUT.pack.gz      KIT: see ada/build/kits.ads. WORK: folder of ../native-compiler/setup.sh, ../browser-compiler/setup.sh and setup.sh of this folder
// The compiler of the IDE compiles the runtime here, as the runtime's own project files say (prepare.py).
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdtempSync, mkdirSync, rmSync, cpSync, symlinkSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { gzipSync } from 'node:zlib'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { KITS, compileArgs } from '../../src/compiler/driver.js'
import { pool } from '../browser-compiler/node-pool.mjs'

const [kit, tools, target] = process.argv.slice(2), W = process.env.WORK, L = W + '/browser/gnat', A = W + '/ada-machine/ada-machine-spikes', here = import.meta.dirname, b = KITS[kit], tmp = mkdtempSync(tmpdir() + '/pack-'), t0 = Date.now()
const files = {}, put = (dir, folder) => { if (existsSync(folder)) for (const f of readdirSync(folder)) if (/\.ad[sb]$/.test(f)) files[`${dir}/${f}`] ??= readFileSync(join(folder, f)) }

// The runtime: sources, C and assembler parts, linker scripts
mkdirSync(tmp + '/bin'); for (const f of readdirSync(L + '/bin')) symlinkSync(f === 'llvm-gcc' ? here + '/llvm-gcc' : `${L}/bin/${f}`, `${tmp}/bin/${f}`)
const gpr = readdirSync(W + '/alire/cache/toolchains').find(f => /^gprbuild_/.test(f)), env = { ...process.env, GNAT_LLVM: L, GNAT_LLVM_PREFIX: L, PATH: `${tmp}/bin:${W}/alire/cache/toolchains/${gpr}/bin:${process.env.PATH}` }
execFileSync('python3', [here + '/prepare.py', W + '/runtimes/runtimes', b.runtime, tmp + '/rts'], { env, stdio: ['ignore', 'inherit', 'inherit'] })
const { units, defsyms, scripts } = JSON.parse(readFileSync(tmp + '/rts/rts.json'))
for (const x of [...defsyms, ...scripts.map(s => '-T/ld/' + s)]) if (!b.link.includes(x)) throw new Error(`${kit}: the runtime asks the linker for ${x}; see ada/build/kits.adb`)
put('/rts', tmp + '/rts/rts'); for (const f of readdirSync(tmp + '/rts/ld')) files['/ld/' + f] = readFileSync(`${tmp}/rts/ld/${f}`)
// A source that the runtime leaves out would be found, but not linked. Bodies of subunits have no object of their own.
for (const f of Object.keys(files)) { const n = /^\/rts\/(.*)\.ad[sb]$/.exec(f)?.[1]; if (n && !units[n + '.ads'] && !units[n + '.adb'] && !/^\s*separate\s*\(/im.test(files[f].toString('latin1').replace(/--.*$/gm, ''))) delete files[f] }

// The crates for the board, with corrections to them
const chip = { pico: 'rp2040', uno: 'atmega328p', esp32c3: 'esp32c3' }[b.board], own = [`${chip}_hal`, `${chip}_pac`]
if (b.board === 'esp32c3') {                       // what ada-machine's crate lacks (data/crates), and two corrections to its UART
  for (const c of own) cpSync(`${A}/${c}/src`, `${tmp}/ada-machine-spikes/${c}/src`, { recursive: true })
  execFileSync('patch', ['-s', '-p1', '-i', here + '/../esp32c3/esp32c3-uart.patch'], { cwd: tmp })
  put('/lib', here + '/../../data/crates/esp32c3_hal'); for (const c of own) put('/lib', `${tmp}/ada-machine-spikes/${c}/src`)
} else put('/lib', A + (b.board === 'pico' ? '/spike1_pico_board/config' : '/spike2_avr/config'))
for (const c of [...own, 'machine', 'machine_blocking', 'machine_async', 'machine_regmap', 'bme280', ...(b.tasks ? ['machine_tasking'] : [])]) for (const d of ['src', 'config']) put('/lib', `${A}/${c}/${d}`)

// Its Ada units
const { exec, close } = await pool(tools, files), libraries = { gnat: [], gnarl: [] }
await Promise.all(Object.entries(units).map(async ([f, [library, ...switches]]) => {
  const n = f.slice(0, -4), r = await exec('gnat1', compileArgs(b, switches, '/rts/' + f), {}, [`/${n}.ali`, `/${n}.bc`])
  if (r.code) { console.log(`not compiled: ${f}: ${(r.trap || r.out).split('\n').slice(0, 3).join(' ')}`); process.exitCode = 1; return }
  files[`/rts/${n}.ali`] = r.files[`/${n}.ali`]; writeFileSync(`${tmp}/${n}.bc`, r.files[`/${n}.bc`]); libraries[library].push(n + '.bc')
})); await close()
for (const f of readdirSync(tmp + '/rts/obj')) { execFileSync(L + '/bin/llvm-objcopy', ['-D', '-g', `${tmp}/rts/obj/${f}`, `${tmp}/${f}`]); libraries[existsSync(`${tmp}/${f.replace(/o$/, 'bc')}`) ? 'clash' : 'gnat'].push(f) }
for (const [n, l] of Object.entries(libraries)) if (l.length) { execFileSync(L + '/bin/llvm-ar', ['rcsD', `lib${n}.a`, ...l.sort()], { cwd: tmp }); files[`/ld/lib${n}.a`] = readFileSync(`${tmp}/lib${n}.a`) }
rmSync(tmp, { recursive: true })

// Pack: length of the index, index as JSON, contents
const names = Object.keys(files).sort(), index = Buffer.from(JSON.stringify(names.map(n => [n, files[n].length]))), len = Buffer.alloc(4); len.writeUInt32LE(index.length)
const all = Buffer.concat([len, index, ...names.map(n => files[n])]), gz = gzipSync(all, { level: 9 }); writeFileSync(target, gz)
console.log(`${kit}: ${Object.values(libraries).flat().length} parts of the runtime, ${names.length} files, ${(all.length / 1e6).toFixed(1)} MB, ${(gz.length / 1e6).toFixed(2)} MB compressed, ${((Date.now() - t0) / 1000).toFixed(0)} s`)
