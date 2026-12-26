// SPDX-License-Identifier: AGPL-3.0-or-later
// Measures in rp2040js how deep the stack gets below each subprogram; check.mjs loads this in front of run-pico.mjs.
// STARTS: file with the addresses of the subprograms as JSON. RESULT: file for { address: [deepest, calls] }.
// TASKS: file with [{ address, size }] of the stacks of tasks; gets the greatest depth of each as deepest. It is taken from the stack pointer, with
// what an exception saves (down to 192 bytes below the stack: there the record of the task begins), and from the lowest byte of the stack that is no longer zero.
import fs from 'node:fs'
import { createRequire } from 'node:module'
const { CortexM0Core } = createRequire(import.meta.url)(process.env.WORK + '/rp/node_modules/rp2040js/dist/cjs/cortex-m0-core.js')
const starts = new Set(JSON.parse(fs.readFileSync(process.env.STARTS))), max = new Map(), saved = new Map(), run = CortexM0Core.prototype.executeInstruction
const tasks = process.env.TASKS && fs.existsSync(process.env.TASKS) ? JSON.parse(fs.readFileSync(process.env.TASKS)) : [], reach = sp => { for (const t of tasks) if (sp >= t.address - 192 && sp <= t.address + t.size) t.deepest = Math.max(t.deepest || 0, t.address + (t.size & ~7) - sp) }; let memory
// A frame: the subprogram, where it returns to, the stack pointer on entry, its lowest value since.
let frames = []
const pop = () => { const f = frames.pop(), m = max.get(f.at) || max.set(f.at, [0, 0]).get(f.at); m[0] = Math.max(m[0], f.sp - f.low); m[1]++; const up = frames.at(-1); if (up) up.low = Math.min(up.low, f.low) }
CortexM0Core.prototype.exceptionEntry = (f => function (n) { reach(this.SP - 32 - (this.SP & 4)); saved.set(this.SP, frames); frames = []; return f.call(this, n) })(CortexM0Core.prototype.exceptionEntry)
// Afterwards the task that runs is the one whose stack pointer is back.
CortexM0Core.prototype.exceptionReturn = (f => function (x) { while (frames.length) pop(); const r = f.call(this, x); frames = saved.get(this.SP) || []; saved.delete(this.SP); return r })(CortexM0Core.prototype.exceptionReturn)
CortexM0Core.prototype.executeInstruction = function () {
  const pc = this.PC, was = frames, op = pc >= 0x10000000 && pc < 0x20000000 ? this.rp2040.flashView.getUint16(pc & 0xffffff, true) : 0, r = run.call(this), now = this.PC, sp = this.SP
  reach(sp); memory = this.rp2040.sram
  if (frames !== was) return r                       // an exception came or went
  const call = ((op & 0xff80) === 0x4780 || (op & 0xf800) === 0xf000) && now !== pc + 2 && now !== pc + 4
  while (frames.length && !call && frames.at(-1).back === now && sp >= frames.at(-1).sp) pop()
  if (starts.has(now) && (call || now !== pc + 2 && now !== pc + 4 && frames.at(-1)?.at !== now && !(frames.at(-1)?.at < now && now === frames.at(-1).at))) frames.push({ at: now, back: this.LR & ~1, sp, low: sp })
  const top = frames.at(-1); if (top && sp < top.low) top.low = sp
  return r
}
process.on('exit', () => {
  for (const t of tasks) { const a = t.address - 0x20000000, i = memory.subarray(a, a + t.size).findIndex(x => x); if (i >= 0) t.deepest = Math.max(t.deepest || 0, (t.size & ~7) - (i & ~3)) }
  if (tasks.length) fs.writeFileSync(process.env.TASKS, JSON.stringify(tasks))
  for (const l of [frames, ...saved.values()]) { frames = l; while (frames.length) pop() } fs.writeFileSync(process.env.RESULT, JSON.stringify(Object.fromEntries(max))) })
