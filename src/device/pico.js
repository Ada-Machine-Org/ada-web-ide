// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes a program to a Raspberry Pi Pico over WebUSB. The Pico must be in its bootloader (BOOTSEL held while it is plugged in),
// whose PICOBOOT interface is described in the RP2040 datasheet, section 2.8.5, and in pico-sdk's boot/picoboot.h.
const FILTER = { vendorId: 0x2e8a, productId: 0x0003 }, MAGIC = 0x431fd10b, FLASH = 0x10000000, RAM_END = 0x20042000, SECTOR = 4096, PAGE = 256
const EXCLUSIVE = 1, REBOOT = 2, ERASE = 3, READ = 0x84, WRITE = 5, EXIT_XIP = 6          // command numbers; the top bit means that data comes in
const STATUS = ['', 'unknown command', 'wrong command length', 'wrong transfer length', 'address outside the memory', 'address not aligned', 'another program wrote at the same time', 'the board is restarting', 'unknown error']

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
/** The Pico, not the browser, is why something failed. */
class Refused extends Error {}
class Silent extends Error {}

class Boot {
  constructor(dev, patience) { this.dev = dev; this.patience = patience; this.token = 1 }
  /** WebUSB waits for ever. This does not. */
  within(p, ms = this.patience) { let t; return Promise.race([p, new Promise((_, no) => { t = setTimeout(() => no(new Silent('the Pico does not answer')), ms) })]).finally(() => clearTimeout(t)) }
  async open() {
    await this.claim()
    // An earlier upload may have been broken off anywhere, even inside the data of a command. So put the interface in order first, as picotool does.
    try { await this.reset(); await this.command(EXCLUSIVE, [1], 1) } catch (e) {
      if (!(e instanceof Refused || e instanceof Silent)) throw e
      await this.dev.close(); await this.claim(); await this.reset(); await this.command(EXCLUSIVE, [1], 1)      // closing also drops transfers that still wait
    }
  }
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
    await this.within(this.dev.controlTransferOut({ requestType: 'vendor', recipient: 'interface', request: 0x41, value: 0, index: this.iface }))
  }
  async why() {
    const r = await this.within(this.dev.controlTransferIn({ requestType: 'vendor', recipient: 'interface', request: 0x42, value: 0, index: this.iface }, 16)).catch(() => null)
    const n = r?.data?.byteLength >= 8 ? r.data.getUint32(4, true) : 0; return STATUS[n] || 'the Pico refused'
  }
  async ok(p) { const r = await this.within(p); if (r.status !== 'ok') throw new Refused(await this.why()); return r }
  /** args: 32-bit words, or bytes if size is 1. data goes out with WRITE; length comes in with READ. */
  async command(id, args = [], size = 4 * args.length, { data, length = data?.length ?? 0 } = {}) {
    const b = new DataView(new ArrayBuffer(32)); b.setUint32(0, MAGIC, true); b.setUint32(4, this.token++, true); b.setUint8(8, id); b.setUint8(9, size); b.setUint32(12, length, true)
    args.forEach((x, i) => size === 1 ? b.setUint8(16 + i, x) : b.setUint32(16 + 4 * i, x, true))
    await this.ok(this.dev.transferOut(this.out, b.buffer))
    let got = null
    if (id & 0x80) { const r = await this.ok(this.dev.transferIn(this.in, length)); got = new Uint8Array(r.data.buffer, r.data.byteOffset, r.data.byteLength); if (got.length !== length) throw new Refused('the Pico sent too little') } else if (length) await this.ok(this.dev.transferOut(this.out, data))
    // Each command ends with an acknowledgement against the direction of its data. Like picotool, one byte instead of an empty packet.
    if (id & 0x80) await this.ok(this.dev.transferOut(this.out, new Uint8Array(1))); else await this.ok(this.dev.transferIn(this.in, 64))
    return got
  }
}

/**
 * Write an image to the start of the flash, compare, and start it. progress(step, 0..1).
 * The first sector is erased first and written last, after all others were compared. The boot ROM starts nothing without it,
 * so an upload that is broken off, or arrives damaged, leaves a Pico that shows up in bootloader mode again.
 */
export async function write(dev, image, progress = () => {}, { patience = 10000, room = 2 * 1024 * 1024 } = {}) {
  if (image.length > room) throw new UploadError('The program is too large', `It has ${image.length} bytes, the flash memory ${room}.`)
  const pico = new Boot(dev, patience), size = Math.ceil(image.length / PAGE) * PAGE, bytes = new Uint8Array(size).fill(0xff); bytes.set(image)
  const sectors = Array.from({ length: Math.ceil(size / SECTOR) }, (_, i) => i * SECTOR), rest = sectors.slice(1); let step = 'Connect', done = 0
  const run = async (s, list, f) => { step = s; for (const at of list) { progress(s, done++ / (3 * sectors.length)); await f(at, bytes.slice(at, at + SECTOR)) } }
  const erase = at => pico.command(ERASE, [FLASH + at, SECTOR]), put = (at, data) => pico.command(WRITE, [FLASH + at, data.length], 8, { data })
  const compare = async (at, want) => { const got = await pico.command(READ, [FLASH + at, want.length], 8, { length: want.length }); if (want.some((x, i) => x !== got[i])) throw new UploadError('The program did not arrive intact', 'What the Pico holds differs from what was sent, so it was not started. Try again. If it stays like this, its flash memory may be worn out or too small.') }
  try {
    progress('Connect', 0); await pico.open(); await pico.command(EXIT_XIP)
    await run('Erase', sectors, erase); await run('Write', rest, put); await run('Compare', rest, compare)
    await run('Write', [0], put); await run('Compare', [0], async (at, want) => { try { await compare(at, want) } catch (e) { await erase(0).catch(() => {}); throw e } })
    step = 'Start'; progress('Start', 1)
    // The board leaves the bus when it restarts, perhaps before its answer is through.
    await pico.command(REBOOT, [0, RAM_END, 500]).catch(e => { if (e instanceof Refused || e instanceof Silent) throw new UploadError('Written, but not started', 'The program is on the Pico, but it did not restart. Unplug it and plug it in again without BOOTSEL.', e) })
  } catch (e) {
    if (e instanceof UploadError) throw e
    throw new UploadError('The upload stopped', `At "${step}": ${e.message.replace(/\.$/, '')}. Hold BOOTSEL and plug in the Pico again.`, e)
  } finally { await Promise.race([dev.close().catch(() => {}), new Promise(r => setTimeout(r, 1000))]) }
}
