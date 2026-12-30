// SPDX-License-Identifier: AGPL-3.0-or-later
// Checks the figures of ada/costs against objdump (GNU's, LLVM's for RISC-V), against the frames LLVM notes, and against the stack measured in
// rp2040js, simavr and Espressif's QEMU.
//   WORK=... node test/costs/check.mjs [image.elf ...]      WORK: folder of experiments/native-compiler/setup.sh, after experiments/browser-compiler/check.mjs
// Images for the ESP32-C3, from build.mjs, need QEMU=... (experiments/esp32c3/setup.sh) and OBJDUMP=llvm-objdump, but neither WORK nor simavr.
import { readFileSync, writeFileSync, readdirSync, existsSync, mkdtempSync, rmSync } from 'node:fs'
import { spawnSync } from 'node:child_process'
import { tmpdir } from 'node:os'
import { fileURLToPath } from 'node:url'
import { load } from '../../src/core/ada.js'
import { stackFrames } from '../../src/compiler/image.js'

const W = process.env.WORK, here = fileURLToPath(new URL('.', import.meta.url)), tmp = mkdtempSync(tmpdir() + '/costs-'), costs = await load('costs'), harness = W + '/ada-machine/ada-machine-spikes/sim/avr'
const sh = (cmd, args, env = {}) => { const r = spawnSync(cmd, args, { env: { ...process.env, ...env }, encoding: 'utf8', maxBuffer: 1e9 }); if (r.error) throw r.error; return r }
const cc = (out, ...src) => { const r = sh('cc', ['-O2', '-Davr_run=measured_run', '-o', `${tmp}/${out}`, ...src, here + 'stack-uno.c', '-I' + W + '/sim/include/simavr', W + '/sim/lib/libsimavr.a', '-lelf', '-lm', '-lpthread']); if (r.status) throw new Error(r.stderr) }
const files = process.argv.slice(2).length ? process.argv.slice(2) : readdirSync(W + '/out').filter(d => !/^(pico|uno|esp32c3)-/.test(d)).map(d => `${W}/out/${d}/main.elf`).filter(existsSync), machine = f => readFileSync(f).readUInt16LE(18)
if (files.some(f => machine(f) === 83)) { cc('led', here + '../../experiments/native-compiler/uno-led.c'); cc('harness', harness + '/avr_harness.c', harness + '/bme280_model.c') }
const n = { images: 0, subprograms: 0, counted: 0, frames: 0, 'other frame': 0, 'measured, with a limit': 0, 'equal to it': 0, 'measured, lower bound': 0, wrong: 0 }
const wrong = (...a) => { n.wrong++; console.log('WRONG', ...a) }
for (const f of files) {
  const elf = readFileSync(f), avr = machine(f) === 83, riscv = machine(f) === 243, name = f.split('/').at(-2) + '/' + f.split('/').at(-1), { subprograms: all } = costs.exchange('analyse', { declared: [] }, elf).value; n.images++; n.subprograms += all.length
  // Instructions and sizes. objdump shows data between code as .word, .short, .byte.
  const tool = t => riscv ? process.env.OBJDUMP || 'llvm-objdump' : avr ? `${W}/tc/avr/bin/avr-${t}` : `${W}/tc/arm/bin/arm-eabi-${t}`, places = []
  for (const l of sh(tool('objdump'), [riscv ? '-d' : '-dw', f]).stdout.split('\n')) { const m = /^\s*([0-9a-f]+):\s+[0-9a-f ]+\t(\S+)/.exec(l); if (m && !/^\.(word|short|byte)/.test(m[2])) places.push(parseInt(m[1], 16)) }
  const at = new Map(all.map(s => [s.address, s])), size = new Map()
  if (riscv) for (const l of sh(tool(), ['-t', f]).stdout.split('\n')) { const m = /^([0-9a-f]{8}) .{6}F \.text\s+([0-9a-f]+)/.exec(l); if (m && parseInt(m[2], 16)) size.set(parseInt(m[1], 16), Math.max(size.get(parseInt(m[1], 16)) || 0, parseInt(m[2], 16))) }
  if (!riscv) for (const l of sh(tool('readelf'), ['-sW', f]).stdout.split('\n')) { const m = /^\s*\d+:\s+([0-9a-f]+)\s+(\d+)\s+FUNC\s/.exec(l); if (m && +m[2]) { const a = parseInt(m[1], 16) & (avr ? ~0 : ~1); size.set(a, Math.max(size.get(a) || 0, +m[2])) } }
  for (const [a, z] of size) { const s = at.get(a), k = places.filter(p => p >= a && p < a + z).length; n.counted++; if (s?.size !== z || s.instructions !== k) wrong(name, s?.name, 'size', s?.size, z, 'instructions', s?.instructions, k) }
  // LLVM's frames leave out the return address of AVR, and the registers that an interrupt handler saves first.
  const named = new Map(all.map(s => [s.name, s])); for (const x of stackFrames(elf)) { const s = named.get(x.name); if (!s) continue; n.frames++; const own = s.stack - (avr ? 2 : 0); if (own < x.size) wrong(name, s.name, 'frame', own, x.size); else if (own > x.size) { n['other frame']++; console.log(`note  ${name} ${s.name}: frame ${own}, LLVM says ${x.size}`) } }
  // Stack in the emulator. stack-esp32c3.mjs follows one stack only, not those of several tasks.
  if (riscv && all.some(s => s.name === '__gnat_context_switch')) { n['not measured'] = (n['not measured'] || 0) + 1; continue }
  // GCC's helper for switches does not return to where it was called.
  const from = all.filter(s => !/^__gnu_thumb1_case/.test(s.name)).map(s => s.address), starts = tmp + '/starts', result = tmp + '/result', out = tmp + '/serial'; writeFileSync(starts, avr ? from.join('\n') : JSON.stringify(from)); rmSync(result, { force: true })
  const stacks = f.replace(/[^/]+$/, 'tasks.json'), env = { STARTS: starts, RESULT: result, TASKS: tmp + '/tasks' }, sensor = /climate|spike/.test(name), secs = process.env.SECONDS || '3'
  const flash = f.replace(/main\.elf$/, 'flash.elf'), image = existsSync(flash) ? flash : f                       // with the constants, which simavr leaves out of main.elf
  rmSync(env.TASKS, { force: true }); if (existsSync(stacks)) writeFileSync(env.TASKS, readFileSync(stacks))      // from build.mjs
  const r = riscv ? sh('node', [here + 'stack-esp32c3.mjs', f, process.env.SECONDS || '20'], env) : !avr ? sh('node', ['--import', here + 'stack-pico.mjs', here + '../../experiments/native-compiler/run-pico.mjs', f, out, '0x60', secs], env)
    : sensor ? sh(tmp + '/harness', ['--bus', /spi/.test(name) ? 'spi' : 'i2c', '--chip-id', '0x60', '--out', out, '--max-cycles', String(secs * 16e6), image], env) : sh(tmp + '/led', [image, secs], env)
  if (!existsSync(result)) { wrong(name, 'did not run', r.stderr.slice(0, 300)); continue }
  const seen = avr ? readFileSync(result, 'utf8').trim().split('\n').map(l => l.split(' ').map(Number)) : Object.entries(JSON.parse(readFileSync(result))).map(([a, [d, c]]) => [+a, d, c]); let worst = ''; if (!seen.length) wrong(name, 'nothing was measured', r.stderr.slice(0, 300))
  const failed = seen.some(([a]) => at.get(a)?.name === '__gnat_last_chance_handler')
  for (const [a, d] of seen) {
    let s = at.get(a); if (!s) continue
    if (failed && s.failing && d > s.total) s = { ...s, ...s.failing }        // a check failed in this run
    if (s.total === null || s.atLeast) { n['measured, lower bound']++; continue }
    n['measured, with a limit']++; if (d === s.total) n['equal to it']++; else if (d > s.total) wrong(name, s.name, 'stack', s.total, 'measured', d)
    if (process.env.ALL && d !== s.total) worst += ` ${s.name} ${d}<${s.total}`
  }
  if (existsSync(env.TASKS)) for (const t of JSON.parse(readFileSync(env.TASKS))) { n.tasks = (n.tasks || 0) + 1; if (process.env.ALL) console.log('task', t.name, t.deepest, 'of', t.size, 'needs', t.total, t.atLeast ? 'or more' : ''); if (!t.deepest) wrong(name, t.name, 'never ran'); else if (t.total !== null && !t.atLeast && t.deepest > t.total) wrong(name, t.name, 'stack', t.total, 'measured', t.deepest) }
  if (process.env.ALL) console.log(name, seen.length, 'measured', worst)
}
rmSync(tmp, { recursive: true }); console.log(n); process.exitCode = n.wrong ? 1 : 0
