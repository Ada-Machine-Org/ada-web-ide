// SPDX-License-Identifier: AGPL-3.0-or-later
// Serial ports for tests. FakePort: a USB-serial adapter. FakeUno: an Arduino Uno whose bootloader answers as the source of optiboot does.
// It is no proof for real boards; experiments/serial runs the real bootloaders in an emulator.
// trouble: { busy: number of times it cannot be opened, dead: no bootloader, old: ATmegaBOOT at 57600 baud, chip: its signature, flip: byte that is
// written wrong, stopAt: command from which on nothing is answered, dropOnce: command that is lost once, unplugAt: command at which it is unplugged }
export class FakePort extends EventTarget {
  constructor({ vendor = 0x10c4, product = 0xea60, busy = 0 } = {}) { super(); this.ids = { usbVendorId: vendor, usbProductId: product }; this.busy = busy; this.readable = this.writable = null; this.isOpen = false; this.present = true; this.opens = [] }
  getInfo() { return this.ids }
  async open({ baudRate }) {
    if (this.isOpen) throw Object.assign(new Error('The port is already open.'), { name: 'InvalidStateError' })
    if (this.busy-- > 0 || !this.present) throw Object.assign(new Error('Failed to open serial port.'), { name: 'NetworkError' })
    this.isOpen = true; this.rate = baudRate; this.opens.push(baudRate); this.stream()
    this.writable = new WritableStream({ write: async d => { for (const b of d) this.take(b) } })
  }
  stream() { this.readable = new ReadableStream({ start: c => { this.into = c }, cancel: () => { this.into = null } }) }
  take() {}
  async setSignals(s) { if (!this.isOpen) throw new Error('not open'); this.signals = s }
  async close() { if (!this.isOpen) throw new Error('not open'); if (this.readable?.locked || this.writable?.locked) throw new TypeError('A stream is still locked.'); this.isOpen = false; this.into = this.readable = this.writable = null }
  /** The board sends bytes. */
  say(...b) { this.into?.enqueue(Uint8Array.from(b.flat(9))) }
  /** Wrong bits on the line: the browser ends the stream with an error and offers a new one. */
  noise() { const old = this.into; this.stream(); old.error(Object.assign(new Error('A framing error.'), { name: 'FramingError' })) }
  unplug() { this.present = false; const old = this.into; this.readable = this.writable = null; old?.error(Object.assign(new Error('The device has been lost.'), { name: 'NetworkError' })) }
}
export const event = (id, value = 0, level = 2) => [level, id >> 8, id & 255, value >>> 24, value >>> 16 & 255, value >>> 8 & 255, value & 255]

export class FakeUno extends FakePort {
  constructor(trouble = {}) { super({ vendor: 0x2341, product: 0x43, busy: trouble.busy, ...trouble.ids }); this.trouble = trouble; this.flash = new Uint8Array(32768).fill(0xff); this.log = []; this.runs = 0; this.boot = false; this.dtr = false; this.program = null }
  async open(o) { await super.open(o); await this.setSignals({ dataTerminalReady: true }) }                       // as Linux does
  async close() { await super.close(); this.dtr = false }
  async setSignals({ dataTerminalReady: on }) { if (on && !this.dtr) { this.boot = !this.trouble.dead; this.in = []; clearTimeout(this.starting); if (!this.boot) this.run(); else this.starting = setTimeout(() => this.run(), 150) } this.dtr = on }
  /** The program in the flash memory runs, also when nobody talked to the bootloader for a while. program(port) is what it does. */
  run() { this.boot = false; if (this.flash[0] === 0xff) return; this.runs++; clearTimeout(this.starting); this.starting = setTimeout(() => this.program?.(this), 20) }
  take(b) {
    if (!this.boot || this.rate !== (this.trouble.old ? 57600 : 115200)) return
    const i = this.in; i.push(b); const c = String.fromCharCode(i[0]), size = { U: 4, d: 5 + (i[1] << 8 | i[2]), t: 5, B: 22 }[c] ?? 2; if (i.length < size) return
    clearTimeout(this.starting); this.in = []; if (i.at(-1) !== 0x20) return this.run()
    const n = this.log.push(c) - 1; if (n >= this.trouble.stopAt) return
    if (n === this.trouble.dropOnce) { delete this.trouble.dropOnce; return this.run() }
    if (n === this.trouble.unplugAt) return this.unplug()
    const ok = (...x) => this.say(0x14, ...x, 0x10)
    if (c === 'u') return ok(...(this.trouble.chip ?? [0x1e, 0x95, 0x0f]))
    if (c === 'U') this.at = (i[1] | i[2] << 8) * 2
    if (c === 'd') { if (this.at % 128 || size !== 133 || i[3] !== 0x46) throw new Error('not a page'); this.flash.set(i.slice(4, 132), this.at); if (this.trouble.flip >= this.at && this.trouble.flip < this.at + 128) this.flash[this.trouble.flip] ^= 1 }
    if (c === 't') return ok(...this.flash.slice(this.at, this.at + (i[1] << 8 | i[2])))
    ok(); if (c === 'Q') this.run()
  }
}
