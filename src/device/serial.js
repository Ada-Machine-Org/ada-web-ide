// SPDX-License-Identifier: AGPL-3.0-or-later
// Serial ports over Web Serial: choosing one, and sending and receiving bytes. What the bytes mean is decided in Ada (ada/devices).
// Chrome gives a page the USB ids of a port, but no serial number and no name. Nothing about ports is stored here.
import { UploadError } from './pico.js'

const serial = () => globalThis.navigator?.serial
export const supported = () => !!serial()
/** Ports this page may already use, plugged in now. */
export const known = async () => supported() ? serial().getPorts() : []
/** Chrome's own dialog; has to follow a click. It shows all ports: clones of the Uno and adapters use many USB ids. -> port, or null if the person closed the dialog. */
export async function choose() { try { return await serial().requestPort() } catch (e) { if (e.name === 'NotFoundError') return null; throw e } }
export const onPlugged = f => serial()?.addEventListener('connect', e => f(e.target))
export const onGone = f => serial()?.addEventListener('disconnect', e => f(e.target))

const MAKERS = { 0x2341: 'Arduino', 0x2a03: 'Arduino', 0x1a86: 'CH340', 0x0403: 'FTDI', 0x10c4: 'CP210x' }
/** Who made the USB side of a port: Arduino, or one of the chips that clones and adapters use. null: something else. */
export const maker = port => MAKERS[port.getInfo().usbVendorId] ?? null
export const isArduino = port => maker(port) === 'Arduino'
export const alike = (a, b) => { const x = a.getInfo(), y = b.getInfo(); return a === b || x.usbVendorId !== undefined && x.usbVendorId === y.usbVendorId && x.usbProductId === y.usbProductId }

const within = (p, ms, what) => { let t; return Promise.race([p, new Promise((_, no) => { t = setTimeout(() => no(new Error(what)), ms) })]).finally(() => clearTimeout(t)) }
const gone = e => new UploadError('The connection broke off', `The port is gone. Check the cable and plug the board in again.${e?.message ? ` The browser says: ${e.message}` : ''}`, e)

/** An open port. Bytes that arrive are kept until wait takes them. */
export class Line {
  constructor(port) { this.port = port; this.isOpen = false; this.noise = 0 }
  async open(baudRate) {
    await this.close(); this.got = []; this.lost = null; this.closing = false; this.noise = 0
    const opening = this.port.open({ baudRate, bufferSize: 4096 })
    try { await within(opening, 5000, 'It did not open in time.') } catch (e) {
      opening.then(() => this.port.close()).catch(() => {})                     // it may still open, then nobody uses it
      const linux = /Linux/.test(globalThis.navigator?.userAgent || '') && !/Android/.test(navigator.userAgent)
      throw new UploadError('The port could not be opened', `Another program or browser tab may be using it, such as a serial monitor. Close that and try again.${linux ? ' On Linux, your account must also be allowed to use serial ports: it needs the group "dialout", or "uucp" on some systems.' : ''} The browser says: ${e.message}`, e)
    }
    this.isOpen = true; this.reading = this.read()
  }
  async read() {
    // After noise on the line (a wrong bit, bytes that came too fast), the browser offers a new stream. Without one, the port is gone.
    let why = null
    while (this.port.readable && !this.closing) {
      const reader = this.reader = this.port.readable.getReader(); let ended = false
      try { for (;;) { const { value, done } = await reader.read(); if (done) { ended = true; break } if (value.length) { this.got.push(value); this.wake?.() } } } catch (e) { why = e; this.noise++ } finally { reader.releaseLock() }
      if (ended) break
    }
    if (!this.closing) { this.lost = gone(why); this.wake?.() }
  }
  /** What has arrived, as soon as there is something; null if nothing came in time. */
  async wait(ms = Infinity) {
    if (!this.got.length && !this.lost && !this.closing) await new Promise(r => { const t = ms === Infinity ? 0 : setTimeout(r, ms); this.wake = () => { clearTimeout(t); r() } })
    this.wake = null; if (this.got.length) return this.take(); if (this.lost) throw this.lost; return null
  }
  take() { const l = this.got.splice(0), out = new Uint8Array(l.reduce((n, x) => n + x.length, 0)); let at = 0; for (const x of l) { out.set(x, at); at += x.length } return out }
  async send(bytes) {
    if (this.lost || !this.port.writable) throw this.lost || gone()
    const w = this.port.writable.getWriter(); try { await within(w.write(bytes), 5000, 'The port takes no bytes.') } catch (e) { throw gone(e) } finally { w.releaseLock() }
  }
  async signals(on) { try { await this.port.setSignals({ dataTerminalReady: on, requestToSend: on }) } catch (e) { throw gone(e) } }
  /** Gives the port back, whatever state it is in. */
  async close() {
    if (!this.isOpen) return
    this.isOpen = false; this.closing = true; this.wake?.()
    await within((async () => { await this.reader?.cancel().catch(() => {}); await this.reading; await this.port.close() })(), 3000, '').catch(() => {})
  }
}
