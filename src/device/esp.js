// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes a program to an ESP32-C3 over Web Serial. What is said to the loader in its boot ROM is decided in Ada (ada/esp);
// here are only the port, its lines and the clock.
import { load } from '../core/ada.js'
import { UploadError } from './pico.js'

export { UploadError }
const OWN = { usbVendorId: 0x303a, usbProductId: 0x1001 }                       // the USB port inside the chip
const ADAPTERS = [0x303a, 0x10c4, 0x1a86, 0x0403, 0x067b].map(usbVendorId => ({ usbVendorId }))      // Espressif and the usual USB-serial adapters
const serial = () => globalThis.navigator?.serial, sleep = ms => new Promise(r => setTimeout(r, ms))
export const supported = () => !!serial()
const isOwn = p => { const i = p.getInfo?.() ?? {}; return i.usbVendorId === OWN.usbVendorId && i.usbProductId === OWN.usbProductId }
/** Boards that are certainly an Espressif chip and that this page may already use. Behind an adapter could be anything. */
export const known = async () => supported() ? (await serial().getPorts()).filter(p => isOwn(p) && p.connected !== false) : []
/** Chrome's own dialog; has to follow a click. -> port, or null if the person closed the dialog. */
export async function choose() { try { return await serial().requestPort({ filters: ADAPTERS }) } catch (e) { if (e.name === 'NotFoundError') return null; throw e } }

/** Everything that arrives is kept until it is asked for. */
class Line {
  constructor(port) { this.port = port; this.got = []; this.gone = false; this.wake = () => {}; this.reader = port.readable.getReader(); this.writer = port.writable.getWriter(); this.over = this.listen() }
  async listen() {
    for (;;) {
      try { const { value, done } = await this.reader.read(); if (done) break; this.got.push(value); this.wake() } catch (e) {
        // Noise on the line ends the stream but not the port: go on with a new one.
        this.reader.releaseLock(); if (!this.port.readable || this.closing) break; this.reader = this.port.readable.getReader()
      }
    }
    this.gone = true; this.wake()
  }
  async read(ms) {
    if (!this.got.length && !this.gone) { let t; await new Promise(r => { this.wake = r; t = setTimeout(r, ms) }); clearTimeout(t); this.wake = () => {} }
    const l = this.got.splice(0), all = new Uint8Array(l.reduce((s, x) => s + x.length, 0)); let at = 0; for (const x of l) { all.set(x, at); at += x.length } return all
  }
  async close() { this.closing = true; await this.reader.cancel().catch(() => {}); await this.over; try { this.reader.releaseLock() } catch {} try { this.writer.releaseLock() } catch {} await this.port.close() }
}

const access = e => new UploadError('No access to the board', `Another program or browser tab may be using the port. Close it and try again.${/Linux/.test(navigator.userAgent || '') ? ' On Linux your user also has to be in the group dialout (uucp on Arch), then log in again.' : ''} The browser says: ${e.message}`, e)

/** Write an image to the start of the flash, compare, and start it. progress(step, 0..1). -> { started, text } */
export async function write(port, image, progress = () => {}) {
  const esp = await load('esp'); let line, r = esp.exchange('start', { usb: isOwn(port) }, image)
  progress('Connect', 0)
  try { await port.open({ baudRate: 115200, bufferSize: 16384 }) } catch (e) { throw access(e) }
  const signal = async lines => { for (const l of lines) { await port.setSignals({ dataTerminalReady: l.dtr, requestToSend: l.rts }); await sleep(l.ms) } }
  try {
    line = new Line(port)
    while (r.value.state === 'go') {
      const s = r.value; progress(s.step, s.at); let ms = 0, got = new Uint8Array(0)
      try {
        if (s.lines) { await signal(s.lines); if (s.step !== 'Start') await line.read(0) }
        if (r.data.length) { let t; const late = new Promise((_, no) => { t = setTimeout(() => no(new Error('the port takes no data')), 10000) }); await Promise.race([line.writer.write(r.data), late]).finally(() => clearTimeout(t)) }
        const t = performance.now(); got = await line.read(s.wait); ms = Math.ceil(performance.now() - t)
      } catch (e) { console.info('The port:', e.message); line.gone = true }
      r = esp.exchange('next', { ms, gone: line.gone && !got.length }, got)
    }
    if (r.value.state === 'failed') { try { await signal(r.value.lines ?? []) } catch (e) { console.info('The port:', e.message) } throw Object.assign(new UploadError(r.value.title, r.value.text), { unfit: !!r.value.unfit }) }
    progress('Start', 1); return { started: r.value.started, text: r.value.text ?? null }
  } finally { await Promise.race([(async () => line ? line.close() : port.close())().catch(() => {}), sleep(1000)]) }
}
