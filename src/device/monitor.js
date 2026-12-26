// SPDX-License-Identifier: AGPL-3.0-or-later
// Reads what a program sends over its serial port. Finding the events in the bytes is Ada: ada/devices/devices-monitor.ads.
import { load } from '../core/ada.js'
import { Line } from './serial.js'
import { num } from '../ada/model.js'

const tok = (s, i) => s.unit.tree.toks[i]
/** The events a program for this board can report: number -> the constants of type Event_Id with that value. Those of the project come first. */
export function events(analysis, tid) {
  const m = new Map(), all = (analysis.worlds.get(tid)?.units ?? []).flatMap(u => u.symbols).filter(s => s.kind === 'object' && s.constant && s.init && s.type && /event_id$/.test(tok(s, s.type[1] - 1).v))
  for (const s of all.sort((a, b) => !!a.unit.crate - !!b.unit.crate)) { const n = num(tok(s, s.init[0]).s); if (Number.isInteger(n)) (m.get(n) || m.set(n, []).get(n)).push(s) }
  return m
}
/** The rate that package Board sets for its UART, if it is written there as a number. */
export function baudOf(analysis, tid) {
  for (const part of ['body', 'spec']) {
    const l = analysis.units.get(`board@${tid}#${part}`)?.tree.toks ?? []
    for (let i = l.length - 1; i > 0; i--) if (l[i].v === 'baud_hz' && l[i + 1]?.s === '=>') {
      let k = i; while (k > 0 && l[k].s !== ';') if (/^us?art/.test(l[--k].v)) { const n = num(l[i + 2]?.s ?? ''); if (Number.isInteger(n)) return n; break }
    }
  }
  return null
}

export class Monitor {
  /** rows(list) gets what arrived, ended(error) is called once when the port is gone. */
  constructor(port, { baud, mode = 'events', known = [], crates = [], rows, ended = () => {} }) { Object.assign(this, { line: new Line(port), baud, start: { mode, known, crates }, rows, ended }) }
  async open() { this.ada = await load('devices'); await this.line.open(this.baud); this.id = this.ada.call('monitor.start', this.start); this.done = this.run() }
  /** Read the same connection in another way, from now on. */
  show(mode) { this.restart({ mode }) }
  restart(start) { Object.assign(this.start, start); const old = this.id; this.id = this.ada.call('monitor.start', this.start); this.ada.call('monitor.end', { id: old }) }
  async run() {
    let last = null, pending = 0                  // whether there was a pause before the first bytes is not known
    try {
      while (!this.line.closing) {
        const data = await this.line.wait(pending ? 60 : Infinity); if (this.line.closing) break
        const t = performance.now(), r = this.ada.exchange('monitor.feed', { id: this.id, quiet: Math.min(1e6, Math.round(t - (last ?? t))) }, data ?? undefined).value
        if (data) last = t; pending = r.pending; if (r.rows.length) this.rows(r.rows)
      }
    } catch (e) { await this.line.close(); this.ended(e) } finally { this.ada.call('monitor.end', { id: this.id }) }
  }
  async close() { await this.line.close(); await this.done }
}
