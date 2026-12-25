// SPDX-License-Identifier: AGPL-3.0-or-later
// uno-board.c as a serial port of the Web Serial API, for src/device/serial.js.
import { spawn } from 'node:child_process'

export class UnoPort {
  constructor(program, bootloader, dump) {
    this.isOpen = false; this.leds = 0; this.resets = 0; this.sent = 0
    this.board = spawn(program, [bootloader, dump], { stdio: ['pipe', 'pipe', 'inherit'] }); let half = false
    this.board.stdout.on('data', d => { const got = []; for (const b of d) { if (half) { half = false; got.push(b) } else if (b === 0x53) half = true; else if (b === 0x4c) this.leds++; else this.resets++ } if (got.length) this.into?.enqueue(Uint8Array.from(got)) })
  }
  tell(...b) { this.board.stdin.write(Uint8Array.from(b)) }
  getInfo() { return { usbVendorId: 0x2341, usbProductId: 0x0043 } }
  async open({ baudRate: r }) {
    if (this.isOpen) throw Object.assign(new Error('The port is already open.'), { name: 'InvalidStateError' })
    this.isOpen = true; this.rate = r; this.tell(0x42, r & 255, r >> 8 & 255, r >> 16 & 255, 0); await this.setSignals({ dataTerminalReady: true })       // Linux asserts DTR when a port is opened
    this.readable = new ReadableStream({ start: c => { this.into = c }, cancel: () => { this.into = null } })
    this.writable = new WritableStream({ write: async d => { this.sent += d.length; this.tell(0x53, d.length & 255, d.length >> 8, ...d); await new Promise(f => setTimeout(f, d.length * 1e4 / r)) } })
  }
  async setSignals({ dataTerminalReady: on }) { this.tell(0x44, +on) }
  async close() { if (this.readable.locked || this.writable.locked) throw new TypeError('A stream is still locked.'); this.isOpen = false; this.into = null; this.readable = this.writable = null; await this.setSignals({ dataTerminalReady: false }) }
  /** Ends the emulator, which writes its flash memory to the dump. */
  end() { return new Promise(r => { this.board.on('exit', r); this.board.stdin.end() }) }
}
