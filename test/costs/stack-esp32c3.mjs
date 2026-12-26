// SPDX-License-Identifier: AGPL-3.0-or-later
// Measures in Espressif's QEMU how deep the stack gets below each subprogram of a program for the ESP32-C3.
//   QEMU=... node stack-esp32c3.mjs image.elf [seconds]      with STARTS and RESULT as in stack-pico.mjs
// QEMU prints the registers before every instruction of the program, which makes it slow: programs that wait take long.
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import fs from 'node:fs'
import readline from 'node:readline'
import { load } from '../../src/core/ada.js'
import { flashFile } from '../../experiments/esp32c3/qemu.mjs'

const [file, seconds = 10] = process.argv.slice(2), elf = fs.readFileSync(file), starts = new Set(JSON.parse(fs.readFileSync(process.env.STARTS))), max = new Map(), flash = process.env.RESULT + '.flash'
const text = Array.from({ length: elf.readUInt16LE(48) }, (_, i) => elf.readUInt32LE(32) + 40 * i).map(p => [4, 8, 12, 16, 20].map(k => elf.readUInt32LE(p + k))).find(([type, flags]) => type === 1 && flags & 4), [, , first, offset, size] = text
const half = a => elf.readUInt16LE(offset + a - first)
flashFile(flash, (await load('esp')).exchange('image', null, elf).data)
const q = spawn(process.env.QEMU, ['-M', 'esp32c3', '-display', 'none', '-monitor', 'none', '-serial', 'none', '-accel', 'tcg,one-insn-per-tb=on', '-drive', `file=${flash},if=mtd,format=raw`, '-d', 'cpu,nochain', '-dfilter', `0x${first.toString(16)}..0x${(first + size - 1).toString(16)}`], { stdio: ['ignore', 'ignore', 'pipe'] })
const stop = setTimeout(() => q.kill('SIGKILL'), 1000 * seconds)
// A frame: the subprogram, where it returns to, the stack pointer on entry, its lowest value since.
const frames = []; let pc = 0, was = 0, ra = 0, steps = 0
const pop = () => { const f = frames.pop(), m = max.get(f.at) || max.set(f.at, [0, 0]).get(f.at); m[0] = Math.max(m[0], f.sp - f.low); m[1]++; const up = frames.at(-1); if (up) up.low = Math.min(up.low, f.low) }
function step(sp) {
  const next = was + (was && (half(was) & 3) === 3 ? 4 : 2), call = was && pc !== next && ra === next; steps++
  while (frames.length && !call && frames.at(-1).back === pc && sp >= frames.at(-1).sp) pop()
  if (starts.has(pc) && (call || pc !== next && frames.at(-1)?.at !== pc)) frames.push({ at: pc, back: ra, sp, low: sp })
  const top = frames.at(-1); if (top && sp < top.low) top.low = sp
  was = pc
}
for await (const l of readline.createInterface({ input: q.stderr })) {
  const p = /^ pc +([0-9a-f]+)/.exec(l); if (p) { pc = parseInt(p[1], 16); continue }
  const r = /x1\/ra +([0-9a-f]+) x2\/sp +([0-9a-f]+)/.exec(l); if (r) { ra = parseInt(r[1], 16); step(parseInt(r[2], 16)) }
}
clearTimeout(stop); while (frames.length) pop()
fs.rmSync(flash); fs.writeFileSync(process.env.RESULT, JSON.stringify(Object.fromEntries(max))); console.log(steps, 'instructions')
