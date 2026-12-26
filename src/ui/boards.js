// SPDX-License-Identifier: AGPL-3.0-or-later
// Boards on serial ports: upload to the Uno, and reading what the Uno and the Pico report. A port has one user at a time, so an
// upload takes it from the monitor and gives it back.
import { h } from './dom.js'
import { target } from '../platform/targets.js'
import * as serial from '../device/serial.js'
import { UploadError } from '../device/pico.js'
import { write } from '../device/uno.js'
import { Monitor, events, baudOf } from '../device/monitor.js'

const RATES = [9600, 19200, 38400, 57600, 115200, 230400], REAL = ['pico', 'uno']      // boards that run programs from the compiler
export class Boards {
  /** rows(list) gets { tid, sym | name, value } or { tid, text }; draw() is called when the state of a connection has changed. */
  constructor(app, { rows, draw }) {
    this.app = app; this.rows = rows; this.draw = draw; this.links = new Map(); this.ports = new Map(); this.busy = false; this.waiting = null; this.mode = 'events'; this.turn = Promise.resolve()
    serial.onPlugged(p => this.waiting?.(p) || this.resume(p))
  }
  /** What the monitor can be connected to in this project. */
  get readable() { return this.app.project.targets.filter(t => REAL.includes(t)) }
  get reading() { return [...this.links.values()].some(l => l.state === 'open') }
  /** Whether this board is read and its program declares events. */
  reports(tid) { const l = this.links.get(tid); return l?.state === 'open' && l.events.size > 0 }
  reset() { this.waiting = null; for (const l of this.links.values()) l.monitor?.close(); this.links.clear() }

  // ---- monitor -----------------------------------------------------------------
  /** Read a board through this port. tries: right after plugging in, the system may not hand it over yet. */
  read(...a) { return this.turn = this.turn.then(() => this.open(...a)).catch(e => console.warn(e)) }        // one after the other
  /** A port was plugged in: go on reading, if it is clear which board that is. Its object is usually a new one, and two adapters of one kind look the same. */
  resume(port) {
    const links = [...this.links.values()], gone = links.filter(l => l.state === 'gone'), own = gone.find(l => l.port === port); if (own) return this.read(own.tid, port, 5)
    if (links.some(l => l.port === port)) return                                        // of a board that was disconnected here
    const alike = l => l.port && serial.alike(l.port, port), same = gone.filter(alike), away = new Set(links.filter(l => alike(l) && (l.state === 'gone' || l.port.connected === false)).map(l => l.port))
    if (same.length && away.size === 1) return this.read(same[0].tid, port, 5)
    for (const l of same) l.detail = 'Two ports of the same kind were unplugged, so it is not clear which one is back. Connect each one again.'
    if (same.length) this.draw()
  }
  /** A new program runs on a board whose port stayed open during the upload: its events and its rate count from now on. */
  renew(tid, analysis) {
    return this.turn = this.turn.then(() => {
      const l = this.links.get(tid); if (l?.state !== 'open') return
      if ((l.chosen ?? baudOf(analysis, tid) ?? target(tid).baud) !== l.baud) return this.open(tid, l.port, 1, analysis)
      l.events = events(analysis, tid); l.monitor.restart({ known: [...l.events.keys()], crates: this.app.project.crates }); this.draw()
    }).catch(e => console.warn(e))
  }
  async open(tid, port, tries = 1, analysis = this.app.analysis()) {
    await this.release(port); await this.stop(tid)
    const known = events(analysis, tid), old = this.links.get(tid), link = { tid, port, events: known, baud: old?.chosen ?? baudOf(analysis, tid) ?? target(tid).baud, chosen: old?.chosen, state: 'opening', detail: null }
    this.ports.set(tid, port); this.links.set(tid, link); this.draw()
    const mine = () => this.links.get(tid) === link && link.monitor === m         // not after Disconnect either
    const m = link.monitor = new Monitor(port, { baud: link.baud, mode: this.mode, known: [...known.keys()], crates: this.app.project.crates, rows: l => mine() && this.show(link, l),
      ended: () => { if (mine()) { Object.assign(link, { state: 'gone', monitor: null, detail: `Unplugged. Reading goes on when the ${tid === 'uno' ? 'board' : 'adapter'} is plugged in again.` }); this.draw() } } })
    for (;;) {
      try { await m.open(); if (!mine()) return m.close(); link.state = 'open'; break } catch (e) {
        if (!mine()) return; if (--tries > 0) { await new Promise(r => setTimeout(r, 300)); if (mine()) continue; return }
        console.info(e.title || e, e.cause || ''); Object.assign(link, { state: 'failed', monitor: null, detail: `${e.title ? e.title + '. ' : ''}${e.message}` }); break
      }
    }
    this.draw()
  }
  show(link, list) {
    if (link.monitor.line.noise > 2 && !link.noisy) { link.noisy = true; this.draw() }
    this.rows(list.map(r => { if (r.kind !== 'event') return { tid: link.tid, text: r.text, bytes: r.kind === 'bytes' }
      return { tid: link.tid, syms: link.events.get(r.event) ?? [], name: r.name ?? `Event 16#${r.event.toString(16).toUpperCase().padStart(4, '0')}#`, value: r.value, level: /Error|Warning/.test(r.level) ? r.level : null } }))
  }
  async stop(tid) { const l = this.links.get(tid), m = l?.monitor; if (!l) return; l.monitor = null; l.state = 'closed'; l.detail = null; await m?.close() }
  /** Nobody reads this port any more. */
  async release(port) { for (const l of this.links.values()) if (l.port === port) await this.stop(l.tid) }
  async connect(tid) {
    const port = await serial.choose(); if (!port) return
    if (this.busy && port === this.writingTo) return this.note(tid, 'A program is being written through this port. Wait until that is done.')
    await this.read(tid, port)
  }
  note(tid, detail) { const l = this.links.get(tid) ?? { tid, events: new Map() }; this.links.set(tid, Object.assign(l, { state: 'failed', detail })); this.draw() }
  setMode(mode) { this.mode = mode; for (const l of this.links.values()) l.monitor?.show(mode); this.draw() }
  /** The lines of the monitor about connections. */
  view() {
    const why = !isSecureContext ? 'The browser blocks serial ports on pages opened with http.' : !serial.supported() ? 'This browser cannot reach serial ports. Use Chrome or Edge on a computer.' : null, l = this.readable
    if (!l.length) return null; if (why) return h('p.dim.fine', `${l.map(t => target(t).short).join(' and ')}: ${why}`)
    return h('div.links', l.map(tid => { const t = target(tid), k = this.links.get(tid), on = k?.state === 'open' || k?.state === 'opening', what = tid === 'uno' ? 'Uno' : 'adapter'
      return h('div.conn', h('b', t.short), h('span.dim', k?.state === 'open' ? `Reading at ${k.baud.toLocaleString('en')} baud.` : k?.state === 'opening' ? 'Connecting' : k?.state === 'gone' ? k.detail : 'Not connected.'),
        on && h('label.fine', 'Rate ', h('select', { id: `rate-${tid}`, onchange: e => { k.chosen = +e.target.value; this.read(tid, k.port, 1) } }, [...new Set([...RATES, k.baud])].sort((a, b) => a - b).map(r => h('option', { value: String(r), selected: r === k.baud }, String(r))))),
        on ? h('button', { onclick: async () => { await this.stop(tid); this.draw() } }, `Disconnect ${what}`) : h('button', { disabled: this.busy && tid === 'uno', onclick: () => this.connect(tid) }, `Connect ${what}`),
        k?.state === 'failed' && h('p.note', k.detail), k?.noisy && on && h('p.note', 'Many bytes arrive damaged. The rate may not be the one the program uses.'),
        !on && t.wiring && h('p.dim.fine', t.wiring)) }))
  }

  // ---- upload to the Uno ----------------------------------------------------------
  /** The port of the Uno, if it is clear which one that is: the one used last, or the only one of an Arduino. */
  async guess(tid) {
    const all = await serial.known(), last = this.ports.get(tid); if (last && all.includes(last)) return last
    const l = all.filter(p => serial.isArduino(p) && ![...this.ports].some(([t, q]) => t !== tid && p === q)); return l.length === 1 ? l[0] : null
  }
  /** Write an image, now if the port is known, else as soon as one is chosen. set(state) shows the progress; alive() is false once the build is outdated. */
  async upload(tid, image, { set, alive, analysis, done }) {
    const t = target(tid)
    const run = async port => {
      if (!port || this.busy || !alive()) return
      this.waiting = null; if (this.app.stale) return set({ state: 'failed', step: 'Not uploaded', detail: 'The source has changed since this build. Press Upload again.', action: null })
      this.busy = true; this.writingTo = port; this.ports.set(tid, port)
      try {
        await this.turn; await this.release(port); await write(port, image, (step, at) => set({ state: 'run', writing: true, step: `Upload: ${step}`, at, action: null, detail: null }))
        this.busy = false; set({ state: 'done', writing: false, step: `Written, running on the ${t.short}`, detail: null, real: true })
        if (alive()) { await this.read(tid, port, 1, analysis); if (alive()) done() }
      } catch (e) {
        if (!(e instanceof UploadError)) { console.warn(e); e = new UploadError('The upload stopped', e.message, e) }
        // Perhaps it was the wrong port, so the next try asks for one.
        console.info(e.title, e.cause || ''); this.ports.delete(tid)
        set({ state: 'failed', writing: false, step: e.title, detail: e.message, action: { label: 'Try again', run: ask } })
      } finally { this.busy = false; this.draw() }
    }
    const ask = async () => { const port = await serial.choose(); if (port) run(port); else if (alive() && !this.busy) set({ detail: 'No port chosen. If the Uno is not in the list, check its cable: some cables only carry power.' }) }
    if (!isSecureContext) return set({ state: 'failed', step: 'Compiled, but serial ports need a secure connection', detail: `The browser blocks serial ports on pages opened with http. Open https://${location.host}${location.pathname} instead. The draft here does not appear there, because the browser keeps it separately. Or save the HEX file and write it with avrdude.`, action: null })
    if (!serial.supported()) return set({ state: 'failed', step: 'Compiled, but this browser cannot reach serial ports', detail: 'Use Chrome or Edge on a computer, or save the HEX file and write it with avrdude.', action: null })
    const port = await this.guess(tid); if (!alive()) return; if (port) return run(port)
    set({ state: 'wait', step: 'Compiled, waiting for the board', detail: 'Plug in the Uno and choose its port.', action: { label: `Connect ${t.short}`, run: ask } })
    this.waiting = p => { if (!serial.isArduino(p) || !alive()) return false; run(p); return true }
  }
}
