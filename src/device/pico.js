// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes a program to a Raspberry Pi Pico over WebUSB. The Pico must be in its bootloader (BOOTSEL held while it is plugged in).
// What is sent, and what the answers mean, is decided in Ada: ada/devices/devices-picoboot.ads. Here are only the transfers.
import { load } from '../core/ada.js'
const FILTER = { vendorId: 0x2e8a, productId: 0x0003 }

/** Something went wrong that a person can do something about: a short title and what to do. */
export class UploadError extends Error { constructor(title, message, cause) { super(message, { cause }); this.title = title } }

const usb = () => globalThis.navigator?.usb
export const supported = () => !!usb()
const isPico = d => d.vendorId === FILTER.vendorId && d.productId === FILTER.productId
/** Picos in bootloader mode that this page may already use. */
export const known = async () => supported() ? (await usb().getDevices()).filter(isPico) : []
/** Chrome's own dialog; has to follow a click. -> device, or null if the person closed the dialog. */
export async function choose() { try { return await usb().requestDevice({ filters: [FILTER] }) } catch (e) { if (e.name === 'NotFoundError') return null; throw e } }
/** Calls back when a Pico that this page may use is plugged in, in bootloader mode. */
export const onPlugged = f => usb()?.addEventListener('connect', e => isPico(e.device) && f(e.device))

const SAVE = 'Saving the UF2 file works without it.'
/** Why the browser cannot use a Pico it sees. at: 'open' or 'claim'. */
function access(e, at) {
  const p = `${navigator.userAgentData?.platform || ''} ${navigator.userAgent || ''}`, linux = /Linux/.test(p) && !/Android/.test(p), said = `The browser says: ${e.message}`
  if (e instanceof Silent || e.name === 'NotFoundError' || e.name === 'NetworkError' && at === 'open' && /disconnect/i.test(e.message)) return new UploadError('The Pico is gone or does not answer', `Plug it in again with BOOTSEL held. ${said}`, e)
  if (linux && at === 'open' && e.name === 'SecurityError') return new UploadError('No access to the Pico', `Linux does not let the browser use the Pico yet. Put this line into /etc/udev/rules.d/70-pico.rules, run "sudo udevadm control --reload", then plug in the Pico again: SUBSYSTEM=="usb", ATTRS{idVendor}=="2e8a", ATTRS{idProduct}=="0003", MODE="0660", TAG+="uaccess". ${SAVE}`, e)
  const other = `Another program or browser tab may be using the Pico. Close it and plug in the Pico again with BOOTSEL held.`
  if (/Windows/.test(p)) return new UploadError('No access to the Pico', `Windows needs the WinUSB driver for this once: start Zadig, choose "RP2 Boot (Interface 1)", install WinUSB, then plug in the Pico again. If that is done already: ${other[0].toLowerCase() + other.slice(1)} ${SAVE}`, e)
  return new UploadError('No access to the Pico', `${other} ${said} Saving the UF2 file works too.`, e)
}
class Silent extends Error {}

class Boot {
  constructor(dev, patience) { this.dev = dev; this.patience = patience }
  /** WebUSB waits for ever. This does not. */
  within(p, ms = this.patience) { let t; return Promise.race([p, new Promise((_, no) => { t = setTimeout(() => no(new Silent('the Pico does not answer')), ms) })]).finally(() => clearTimeout(t)) }
  async claim() {
    let at = 'open'
    try {
      await this.within(this.dev.open()); if (!this.dev.configuration) await this.within(this.dev.selectConfiguration(1))
      const i = this.dev.configuration.interfaces.find(i => i.alternates[0].interfaceClass === 0xff), e = i?.alternates[0].endpoints ?? []
      this.out = e.find(x => x.direction === 'out')?.endpointNumber; this.in = e.find(x => x.direction === 'in')?.endpointNumber; this.iface = i?.interfaceNumber
      if (!this.out || !this.in) throw new Error('no PICOBOOT interface')
      at = 'claim'; await this.within(this.dev.claimInterface(this.iface))
    } catch (e) { throw access(e, at) }
  }
  async reset() {
    for (const [dir, n] of [['in', this.in], ['out', this.out]]) await this.within(this.dev.clearHalt(dir, n))
    await this.within(this.dev.controlTransferOut({ requestType: 'vendor', recipient: 'interface', request: 0x41, value: 0, index: this.iface })); return { status: 'ok' }
  }
  /** One transfer, as the Ada side names it. */
  transfer({ do: what, length }, data) {
    if (what === 'reset') return this.reset()
    if (what === 'reclaim') return this.dev.close().then(() => this.claim()).then(() => this.reset())      // closing also drops transfers that still wait
    if (what === 'out') return this.within(this.dev.transferOut(this.out, data.buffer))
    if (what === 'in') return this.within(this.dev.transferIn(this.in, length))
    if (what === 'status') return this.within(this.dev.controlTransferIn({ requestType: 'vendor', recipient: 'interface', request: 0x42, value: 0, index: this.iface }, 16))
    throw new Error(`no transfer ${what}`)
  }
}

/** Write an image to the start of the flash, compare, and start it. progress(step, 0..1). */
export async function write(dev, image, progress = () => {}, { patience = 10000, room = 2 * 1024 * 1024 } = {}) {
  const ada = await load('devices'), id = ada.exchange('picoboot.start', { room }, image).value, pico = new Boot(dev, patience); let ev = { event: 'start' }, data, cause, claimed = false
  try {
    for (;;) {
      const r = ada.exchange('picoboot.next', { id, ...ev }, data), now = r.value; data = undefined
      if (now.do === 'error') throw new UploadError(now.error.title, now.error.message, cause)
      if (now.step) progress(now.step, now.at)
      if (now.do === 'done') return
      if (!claimed) { claimed = true; await pico.claim() }
      try {
        const t = await pico.transfer(now, r.data); ev = { event: t.status === 'ok' ? 'ok' : 'stall' }
        if (t.data) data = new Uint8Array(t.data.buffer, t.data.byteOffset, t.data.byteLength)
      } catch (e) { if (e instanceof UploadError && !now.undo) throw e; cause = e; ev = e instanceof Silent ? { event: 'silent' } : { event: 'gone', message: e.message } }
    }
  } finally { ada.call('picoboot.end', { id }); if (claimed) await Promise.race([dev.close().catch(() => {}), new Promise(r => setTimeout(r, 1000))]) }
}
