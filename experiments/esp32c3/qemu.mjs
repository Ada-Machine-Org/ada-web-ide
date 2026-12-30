// SPDX-License-Identifier: AGPL-3.0-or-later
// An ESP32-C3 in Espressif's QEMU with the real boot ROM. QEMU=<path of qemu-system-riscv32>
// Board has the shape of a Web Serial port, so that src/device/esp.js can write to it. Its reset lines are ours: QEMU has none,
// so a reset starts QEMU again, with the strapping pins that DTR and RTS would leave on a board.
import { spawn } from 'node:child_process'
import { once } from 'node:events'
import net from 'node:net'
import fs from 'node:fs'
import readline from 'node:readline'

const QEMU = process.env.QEMU || 'qemu-system-riscv32', SPI_BOOT = 8, DOWNLOAD = 2, FLASH = 4 * 1024 * 1024
export const sleep = ms => new Promise(r => setTimeout(r, ms))
/** A file with the contents of the flash memory. */
export function flashFile(path, image = new Uint8Array(0)) { const b = Buffer.alloc(FLASH, 0xff); b.set(image); fs.writeFileSync(path, b); return path }

/** Runs what is in the flash for some seconds. -> { serial, pins: [{ ms, real, on }] }: what the program sends, and when it changes a pin,
 * by the chip's timer (as the program last read it) and by the clock on the wall, which runs ahead when this computer is busy. */
export async function run(flash, seconds, pin = 8) {
  let chip = 0, other = ''; const t0 = Date.now(), pins = [], GPIO = { 0x60004008: true, 0x6000400c: false }
  const q = spawn(QEMU, ['-M', 'esp32c3', '-display', 'none', '-monitor', 'none', '-serial', 'file:' + flash + '.serial', '-drive', `file=${flash},if=mtd,format=raw`, '-d', 'trace:memory_region_ops_write,trace:memory_region_ops_read'], { stdio: ['ignore', 'ignore', 'pipe'] })
  readline.createInterface({ input: q.stderr }).on('line', l => {              // one line per write to a register; hundreds of thousands come from reading the time
    const t = /ops_read .*addr 0x60023044 value 0x([0-9a-f]+)/.exec(l); if (t) { chip = parseInt(t[1], 16) / 16000; return }
    if (!l.includes('memory_region_ops_')) other += l + '\n'
    const m = /ops_write .*addr 0x(600040[0-9a-f]+) value 0x([0-9a-f]+)/.exec(l); if (!m) return
    const at = parseInt(m[1], 16); if (at in GPIO && parseInt(m[2], 16) >>> pin & 1) pins.push({ ms: chip, real: Date.now() - t0, on: GPIO[at] })
  })
  const end = once(q, 'close'), early = await Promise.race([sleep(1000 * seconds), end]); if (early) throw new Error(`${QEMU} ended by itself: ${other.slice(-500) || early}`)
  q.kill('SIGKILL'); await end; const serial = fs.readFileSync(flash + '.serial'); fs.rmSync(flash + '.serial'); return { serial, pins }
}

export class Board {
  /** usb: behave like the USB port in the chip; else like a USB-serial adapter with the usual two transistors. */
  constructor(flash, { usb = true, port = 8352, straps = SPI_BOOT } = {}) { this.flash = flash; this.usb = usb; this.at = port; this.straps = straps; this.flag = this.held = false; this.resets = [] }
  getInfo() { return this.usb ? { usbVendorId: 0x303a, usbProductId: 0x1001 } : { usbVendorId: 0x10c4, usbProductId: 0xea60 } }
  async start(straps) {
    this.straps = straps
    this.q = spawn(QEMU, ['-M', 'esp32c3', '-display', 'none', '-monitor', 'none', '-global', `driver=esp32c3.gpio,property=strap_mode,value=${straps}`, '-drive', `file=${this.flash},if=mtd,format=raw`, '-serial', `tcp:127.0.0.1:${this.at},server=on,wait=on`], { stdio: 'ignore' })
    for (let i = 0; i < 100; i++) { const s = net.connect(this.at, '127.0.0.1'); try { await once(s, 'connect'); this.s = s; break } catch { await sleep(50) } }
    this.s.on('data', d => this.out?.enqueue(new Uint8Array(d))); this.s.on('error', () => {})
  }
  async stop() { if (!this.q) return; const q = this.q; this.q = null; this.s?.destroy(); q.kill('SIGTERM'); await once(q, 'close') }
  async open() { this.readable = new ReadableStream({ start: c => { this.out = c } }); this.writable = new WritableStream({ write: d => new Promise(r => this.s ? this.s.write(d, () => r()) : r()) }); await this.stop(); await this.start(this.straps) }
  async close() { this.out = null; this.readable = this.writable = null; await this.stop() }
  /** As the Technical Reference Manual describes the USB port ("CDC-ACM control lines"), and as the circuit of most boards works. */
  async setSignals({ dataTerminalReady: dtr, requestToSend: rts }) {
    const reset = rts && !dtr, was = this.held; this.held = reset
    if (!this.usb) { if (was && !reset) await this.reset(dtr && !rts); return }
    if (!rts) this.flag = dtr
    if (reset && !was) await this.reset(this.flag)
  }
  async reset(download) { const straps = download ? DOWNLOAD : SPI_BOOT; this.resets.push(straps); await this.stop(); await this.start(straps) }
}
