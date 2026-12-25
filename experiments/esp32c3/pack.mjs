// SPDX-License-Identifier: AGPL-3.0-or-later
// Collects what programs for the ESP32-C3 are built from into one file, as ../browser-compiler/pack.mjs does for the other boards.
//   WORK=… node pack.mjs COMPILER_FOLDER OUT.pack.gz      WORK: folder of ../native-compiler/setup.sh and then setup.sh of this experiment
// RISCV may name the folder of the RISC-V toolchain, if it is not $WORK/tc/riscv; OBJCOPY an llvm-objcopy, if there is none in $WORK/browser/sdk.
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdtempSync, rmSync, cpSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { gzipSync } from 'node:zlib'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { KITS, compileArgs } from '../../src/compiler/driver.js'
import { pool } from '../browser-compiler/node-pool.mjs'

const [tools, target] = process.argv.slice(2), W = process.env.WORK, RV = process.env.RISCV || W + '/tc/riscv', A = W + '/ada-machine/ada-machine-spikes', here = import.meta.dirname, b = KITS.esp32c3, L = W + '/tc/llvm'
const env = { ...process.env, GNAT_LLVM_PREFIX: L, PATH: `${L}/bin:${process.env.PATH}` }, tmp = mkdtempSync(tmpdir() + '/pack-')
const files = {}, put = (dir, folder) => { if (existsSync(folder)) for (const f of readdirSync(folder)) if (/\.ad[sb]$/.test(f)) files[`${dir}/${f}`] ??= readFileSync(join(folder, f)) }
put('/rts', RV + '/riscv64-elf/lib/gnat/light-rv32im/gnat'); const own = new Set(Object.keys(files))

// What ada-machine's crate lacks (data/crates), and two corrections to its UART
for (const c of ['esp32c3_hal', 'esp32c3_pac']) cpSync(`${A}/${c}/src`, `${tmp}/ada-machine-spikes/${c}/src`, { recursive: true })
execFileSync('patch', ['-s', '-p1', '-i', join(here, 'esp32c3-uart.patch')], { cwd: tmp })
put('/lib', join(here, '../../data/crates/esp32c3_hal')); for (const c of ['esp32c3_hal', 'esp32c3_pac']) put('/lib', `${tmp}/ada-machine-spikes/${c}/src`)
for (const c of ['esp32c3_pac', 'esp32c3_hal', 'machine', 'machine_blocking', 'machine_async', 'machine_regmap', 'bme280']) for (const d of ['src', 'config']) put('/lib', `${A}/${c}/${d}`)

execFileSync('clang', ['--target=' + b.triple, '-march=rv32imc_zicsr', '-mabi=ilp32', '-c', join(here, 'support/start.S'), '-o', tmp + '/start.o'], { env })
files['/ld/start.o'] = readFileSync(tmp + '/start.o'); files['/ld/esp32c3-ram.ld'] = readFileSync(join(here, 'support/esp32c3-ram.ld'))
execFileSync(process.env.OBJCOPY || W + '/browser/sdk/bin/llvm-objcopy', ['-D', '-g', RV + '/lib/gcc/riscv64-elf/16.1.0/rv32im/ilp32/libgcc.a', tmp + '/libgcc.a']); files['/ld/libgcc.a'] = readFileSync(tmp + '/libgcc.a')

const { exec, close } = await pool(tools, files), units = [...own].filter(f => /\.adb$/.test(f) || !own.has(f.slice(0, -1) + 'b')), made = []
await Promise.all(units.map(async f => {
  const n = f.slice(5, -4), r = await exec('gnat1', compileArgs(b, [...b.rtsFlags, '-gnatg', '-gnatyN', '-gnatws'], f), {}, [`/${n}.ali`, `/${n}.bc`])
  if (r.code) { if (!/subunit/.test(r.out)) console.log(`not compiled: ${f}: ${(r.trap || r.out).split('\n')[0]}`); return }
  files[`/rts/${n}.ali`] = r.files[`/${n}.ali`]; writeFileSync(`${tmp}/${n}.bc`, r.files[`/${n}.bc`]); made.push(n + '.bc')
}))
execFileSync('llvm-ar', ['rcsD', 'libgnat.a', ...made.sort()], { cwd: tmp, env }); files['/ld/libgnat.a'] = readFileSync(tmp + '/libgnat.a'); rmSync(tmp, { recursive: true }); await close()

const names = Object.keys(files).sort(), index = Buffer.from(JSON.stringify(names.map(n => [n, files[n].length]))), len = Buffer.alloc(4); len.writeUInt32LE(index.length)
const all = Buffer.concat([len, index, ...names.map(n => files[n])]), gz = gzipSync(all, { level: 9 }); writeFileSync(target, gz)
console.log(`${target}: ${made.length} of ${units.length} runtime units, ${names.length} files, ${(all.length / 1e6).toFixed(1)} MB, ${(gz.length / 1e6).toFixed(2)} MB compressed`)
