// SPDX-License-Identifier: AGPL-3.0-or-later
// Collect what a board's programs are built from into one file: runtime, crates, linker scripts, C libraries.
//   WORK=... node pack.mjs KIT COMPILER_FOLDER OUT.pack.gz      KIT: see KITS in src/compiler/driver.js
// The runtime is compiled here, by the WebAssembly compiler itself. WORK is the folder of ../native-compiler/setup.sh, after check.sh.
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdtempSync, rmSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { gzipSync } from 'node:zlib'
import { join } from 'node:path'
import { tmpdir } from 'node:os'
import { KITS, compileArgs } from '../../src/compiler/driver.js'
import { pool } from './node-pool.mjs'

const [kit, tools, target] = process.argv.slice(2), tasking = kit === 'pico-tasking', W = process.env.WORK, A = W + '/ada-machine/ada-machine-spikes', b = KITS[kit], board = b.board, pico = board === 'pico'
const sources = d => existsSync(d) ? readdirSync(d).filter(f => /\.ad[sb]$/.test(f)).map(f => [f, join(d, f)]) : []
const gnarl = new Set(), files = {}, put = (dir, list) => { for (const [f, p] of list) files[`${dir}/${f}`] ??= readFileSync(p) }
let rts
if (pico) { const c = W + '/alire/cache/builds', l = readdirSync(c).find(x => x.startsWith('light_rp2040')); rts = join(c, l, readdirSync(join(c, l))[0]); put('/rts', [...sources(rts + '/gnat_user'), ...sources(rts + '/gnat')]) }
/** Changes a runtime file and says so at its top, as the GPL asks. */
const change = (f, was, is) => {
  const s = files['/rts/' + f].toString(), n = s.replace(was, is), note = '--  Modified for the Ada Machine IDE in December 2026, see experiments/browser-compiler/pack.mjs\n'; if (n === s) throw new Error(`${f} is not as expected`)
  files['/rts/' + f] = Buffer.from(n.startsWith(note) ? n : note + n)
}
if (tasking) {                                     // same configuration as the light runtime, for one core
  const t = join(W, 'tasking', readdirSync(W + '/tasking').find(x => x.startsWith('light_tasking_rp2040'))), conf = files['/rts/light_rp2040_config.ads'].toString()
  for (const k of Object.keys(files)) delete files[k]
  const renamed = conf.replace(/light_rp2040/gi, 'Light_Tasking_RP2040'); if (!/Max_CPUs : constant := +1;/.test(renamed)) throw new Error('the configuration is not for one core')
  for (const d of ['gnarl', 'gnarl/cpus_1']) for (const [f] of sources(`${t}/${d}`)) gnarl.add(f.slice(0, -4) + '.bc')
  files['/rts/light_tasking_rp2040_config.ads'] = Buffer.from(renamed); put('/rts', ['gnat_user', 'gnat', 'gnarl_user', 'gnarl', 'gnarl/cpus_1'].flatMap(d => sources(`${t}/${d}`)))
  // Inline assembler that LLVM reads differently from GNU as: old spellings, and a register this core does not have.
  for (const [f, was, is] of [
    ['s-bbcppr.adb', '"orr r0,r0,r1" ', '"orrs r0, r1" '], ['s-bcpcst.adb', '"lsl r0, #2"', '"lsls r0, r0, #2"'],
    ['s-bbbosu.adb', /Asm \("msr BASEPRI, %0",\s+Inputs => PRI'Asm_Input \("r", To_PRI \(Priority\)\),\s+Volatile => True\);/, 'null;  --  never called on ARMv6-M, which has no BASEPRI'],
    // The heap: this core has no compare-and-swap, so interrupts are off for a moment instead. There is one core only.
    ['s-memory.adb', /with System\.Storage_Elements;/, 'with System.Storage_Elements;\nwith System.Machine_Code; use System.Machine_Code;'],
    ['s-memory.adb', /function Atomic_Compare_Exchange[^]*?"unexpected"\)\);/, 'Mask : Integer_Address;'],
    ['s-memory.adb', /      loop\n         Res := Top;[^]*?      end loop;/, `      Asm ("mrs %0, PRIMASK", Outputs => Integer_Address'Asm_Output ("=r", Mask), Volatile => True);
      Asm ("cpsid i", Clobber => "memory", Volatile => True);
      Res := Top;
      if Max_Size < Storage_Count'(Heap_End'Address - Res) then
         Top := Res + Max_Size;
         Max_Size := 0;
      end if;
      Asm ("msr PRIMASK, %0", Inputs => Integer_Address'Asm_Input ("r", Mask), Clobber => "memory", Volatile => True);
      if Max_Size /= 0 then
         raise Storage_Error;
      end if;`],
  ]) change(f, was, is)
}
if (!pico) { rts = A + '/avrada_rts'; put('/rts', [...sources(rts + '/gnat'), ...sources(rts + '/config'), ['gnat.adc', rts + '/gnat.adc']]) }
if (!pico) {                                       // GNAT 16 also passes the alignment; the runtime was written for an older one
  const is = "$1;\n      Alignment    : SSE.Storage_Count := Standard'Maximum_Alignment)", was = /(procedure SS_Allocate\s+\(Addr\s*: out (?:System\.)?Address;\s+Storage_Size : SSE\.Storage_Count)\)/
  change('s-secsta.ads', was, is); change('s-secsta.adb', was, is)
  change('s-memory.adb', '(Intrinsic, c_free, "__builtin_free")', '(C, c_free, "free")')                       // LLVM has no such intrinsic
}
const own = new Set(Object.keys(files))
put('/lib', sources(A + (pico ? '/spike1_pico_board/config' : '/spike2_avr/config')))
for (const c of [...(pico ? ['rp2040_hal', 'rp2040_pac'] : ['atmega328p_hal', 'atmega328p_pac']), 'machine', 'machine_blocking', 'machine_async', 'machine_regmap', 'bme280', ...(tasking ? ['machine_tasking'] : [])]) put('/lib', [...sources(`${A}/${c}/src`), ...sources(`${A}/${c}/config`)])

// C libraries, startup code and scripts, as the native experiment uses them
const native = `${W}/out/blink-${board}-llvm-small`, strip = p => { const t = mkdtempSync(tmpdir() + '/pack-'); execFileSync(`${W}/tc/${pico ? 'arm/bin/arm-eabi' : 'avr/bin/avr'}-objcopy`, ['-D', '-g', p, t + '/x']); const r = readFileSync(t + '/x'); rmSync(t, { recursive: true }); return r }
const gnu = (...a) => execFileSync(`${W}/tc/${pico ? 'arm/bin/arm-eabi' : 'avr/bin/avr'}-gcc`, [...(pico ? ['-mcpu=cortex-m0plus', '-mthumb'] : ['-mmcu=atmega328p']), ...a], { encoding: 'utf8' }).trim()
for (const p of [...b.start, ...b.libs].filter(p => !/libgna(t|rl)\.a$/.test(p))) {
  const f = p.split('/').pop(), here = `${native}/${f}`
  files[p] = strip(existsSync(here) ? here : f === 'libgcc.a' ? gnu('-print-libgcc-file-name') : gnu('-print-file-name=' + f))
}
if (pico) { files['/ld/common-ROM.ld'] = readFileSync(rts + '/ld/common-ROM.ld'); files['/ld/memory-map.ld'] = readFileSync(rts + '/ld/flash-2/memory-map.ld') } else files['/ld/avr5.ld'] = readFileSync(native + '/avr5.ld')

// The runtime library
const { exec, close } = await pool(tools, files), units = [...own].filter(f => /\.adb$/.test(f) || (f.endsWith('.ads') && !own.has(f.slice(0, -1) + 'b'))), t0 = Date.now()
const tmp = mkdtempSync(tmpdir() + '/pack-'), made = []
await Promise.all(units.map(async f => {
  // The Pico's Float operations live in its boot ROM. LLVM asks for them only while it generates code, when lld takes no more bitcode: machine code for this one.
  const n = f.slice(5, -4), o = n + (n === 's-bootro' ? '.o' : '.bc'), args = compileArgs(b, [...b.rtsFlags, '-gnatg', '-gnatyN', '-gnatws'], f), r = await exec('gnat1', o.endsWith('.o') ? args.filter(a => a !== '-emit-llvm') : args, {}, [`/${n}.ali`, `/${o}`])
  if (r.code) { if (!/subunit/.test(r.out)) console.log(`not compiled: ${f}: ${(r.trap || r.out).split('\n')[0]}`); return }
  files[`/rts/${n}.ali`] = r.files[`/${n}.ali`]; writeFileSync(`${tmp}/${o}`, r.files[`/${o}`]); made.push(o)
}))
for (const [lib, l] of [['libgnat.a', made.filter(f => !gnarl.has(f))], ['libgnarl.a', made.filter(f => gnarl.has(f))]]) if (l.length) { execFileSync(W + '/tc/llvm/bin/llvm-ar', ['rcsD', lib, ...l.sort()], { cwd: tmp }); files['/ld/' + lib] = readFileSync(`${tmp}/${lib}`) } rmSync(tmp, { recursive: true }); await close()
console.log(`${kit}: ${made.length} of ${units.length} runtime units compiled in ${((Date.now() - t0) / 1000).toFixed(1)} s`)

// Pack: length of the index, index as JSON, contents
const names = Object.keys(files).sort(), index = Buffer.from(JSON.stringify(names.map(n => [n, files[n].length]))), len = Buffer.alloc(4); len.writeUInt32LE(index.length)
const all = Buffer.concat([len, index, ...names.map(n => files[n])]), gz = gzipSync(all, { level: 9 }); writeFileSync(target, gz)
console.log(`${target}: ${names.length} files, ${(all.length / 1e6).toFixed(1)} MB, ${(gz.length / 1e6).toFixed(2)} MB compressed`)
