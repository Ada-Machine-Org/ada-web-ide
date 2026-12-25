// SPDX-License-Identifier: AGPL-3.0-or-later
// SIMULATED. Stands where the uploader for the Uno and the serial monitor will be (those for the Pico and the ESP32-C3 are in src/device), and where
// the compiler has no kit yet (see kitFor in src/compiler/driver.js). Its build
// steps, sizes, transfers and measurements are invented.
import { target } from '../platform/targets.js'
import { num } from '../ada/model.js'

export const sleep = ms => new Promise(r => setTimeout(r, SPEED * ms))
let SPEED = 1
export const setSpeed = s => { SPEED = s }

const loaded = new Set()

/** Pretended build for a target without a compiler. */
export async function* build(analysis, tid) {
  const t = target(tid), w = analysis.worlds.get(tid), own = w.units.filter(u => u.origin === 'project')
  const names = [...new Set(own.map(u => u.name))]
  if (!loaded.has(t.compiler)) { yield { step: `Load ${t.compiler}`, at: 0.04 }; await sleep(500); loaded.add(t.compiler) }
  for (const [i, n] of names.entries()) { yield { step: `Compile ${n}`, at: 0.1 + 0.7 * i / names.length }; await sleep(90 + 40 * (n.length % 5)) }
  yield { step: 'Bind', at: 0.84 }; await sleep(120)
  yield { step: 'Link', at: 0.92 }; await sleep(220)
  const tokens = own.reduce((s, u) => s + u.tree.toks.length, 0)
  yield { step: 'Done', at: 1, flash: Math.round(t.sim.flash + tokens * t.sim.perToken), ram: Math.round(t.sim.ram + tokens * 0.06) }
}

export async function* upload(tid) {
  const steps = target(tid).sim.steps
  for (const [i, s] of steps.entries()) {
    const n = s === 'Write' || s === 'Verify' ? 12 : 1
    for (let k = 0; k < n; k++) { yield { step: s, at: (i + k / n) / steps.length }; await sleep(n > 1 ? 60 : 260) }
  }
  yield { step: 'Running', at: 1 }
}

/** What each running program would say, derived from the constants in the source. */
export class Firmware {
  constructor(tid, analysis) {
    this.tid = tid; this.sim = target(tid).sim; this.t = this.sim.start; this.alarm = false; this.n = 0
    this.reports = this.events(analysis)
  }
  events(an) {
    const all = [...an.units.values()].flatMap(u => u.symbols).filter(s => s.kind === 'object' && s.constant && s.init && s.type && /event_id$/.test(s.unit.tree.toks[s.type[1] - 1].v))
    const by = v => all.find(s => num(s.unit.tree.toks[s.init[0]].s) === v)
    const e = { measured: by(0x1000), raised: by(0x1002), cleared: by(0x1003) }
    return e.measured ? e : null
  }
  tick() {                                       // -> [{ sym, value }]
    if (!this.reports) return []
    this.n++; this.t += Math.sin(this.n / 9 + this.sim.phase) * 0.28 + (((this.n * 7919) % 11) - 5) * 0.012
    const out = [{ level: 'Info', sym: this.reports.measured, value: Math.round(this.t * 100) }]
    if (!this.alarm && this.t >= 28 && this.reports.raised) { this.alarm = true; out.push({ level: 'Info', sym: this.reports.raised }) }
    else if (this.alarm && this.t <= 26.5 && this.reports.cleared) { this.alarm = false; out.push({ level: 'Info', sym: this.reports.cleared }) }
    return out
  }
}
