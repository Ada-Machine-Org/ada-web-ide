// SPDX-License-Identifier: AGPL-3.0-or-later
// A Pico in bootloader mode for tests: a WebUSB device that answers PICOBOOT as the boot ROM's source does (usb_boot_device.c,
// async_task.c), with the rules of flash memory. It is no proof for real boards. trouble: { deny, silent, halted, flip: byte that arrives wrong,
// unplugAt: command, hangAt: transfer that the browser never gets through }. What an upload leaves behind stays until the interface is reset.
export class FakePico {
  constructor(trouble = {}) {
    this.vendorId = 0x2e8a; this.productId = 3; this.opened = false; this.configuration = null; this.claimed = false; this.trouble = trouble
    this.flash = new Uint8Array(2 * 1024 * 1024).fill(0x5a); this.log = []; this.halted = !!trouble.halted; this.xip = true; this.next = null; this.reply = []; this.status = 0; this.rebooted = false; this.present = true; this.count = 0
  }
  here() { if (!this.present) throw Object.assign(new Error('The device was disconnected.'), { name: 'NotFoundError' }) }
  async open() { this.here(); if (this.trouble.deny) throw Object.assign(new Error('Access denied.'), { name: 'SecurityError' }); this.opened = true }
  async close() { this.opened = false; this.claimed = false }
  async selectConfiguration() {
    const e = (direction, endpointNumber) => ({ direction, endpointNumber, type: 'bulk', packetSize: 64 }), i = (interfaceNumber, interfaceClass, endpoints) => ({ interfaceNumber, alternates: [{ interfaceClass, endpoints }] })
    this.configuration = { interfaces: [i(0, 8, [e('in', 1), e('out', 2)]), i(1, 255, [e('out', 3), e('in', 4)])] }
  }
  async claimInterface(n) { if (n !== 1) throw new Error('protected interface'); this.claimed = true }
  async clearHalt() { this.here(); this.unhalted = true }
  async controlTransferOut(s) { this.here(); if (s.request === 0x41 && s.index === 1) { if (this.unhalted) this.halted = false; this.next = null; this.reply = [] } return { status: 'ok' } }
  async controlTransferIn(s) { this.here(); const v = new DataView(new ArrayBuffer(16)); if (s.request === 0x42) v.setUint32(4, this.status, true); return { status: 'ok', data: v } }
  /** The ROM takes the packet of a wrong command and halts what follows. */
  stall(status) { this.status = status; this.halted = true; return { status: 'ok', bytesWritten: 32 } }
  use(n, want) { this.here(); if (!this.claimed || n !== want) throw new Error('not claimed'); if (this.trouble.silent || this.trouble.hangAt === this.count++) return new Promise(() => {}); return null }
  async transferOut(n, data) {
    await this.use(n, 3); if (this.halted) return { status: 'stall' }
    const d = ArrayBuffer.isView(data) ? new Uint8Array(data.buffer, data.byteOffset, data.byteLength) : new Uint8Array(data), ok = { status: 'ok', bytesWritten: d.length }
    if (this.next?.ack) { this.next = null; return ok }
    if (this.reply.length) return new Promise(() => {})                                 // the ROM listens again only after its answer was fetched
    if (this.next) {                                                                    // inside the data of WRITE everything is data, a new command too
      const n = this.next, part = d.subarray(0, n.left); part.forEach((x, i) => { this.flash[n.at + i] &= x; if (this.trouble.flip === n.at + i) this.flash[n.at + i] ^= 1 }); n.at += part.length; n.left -= part.length
      if (!n.left) { this.next = null; this.reply.push(new Uint8Array(0)) } return ok
    }
    const v = new DataView(d.buffer, d.byteOffset, d.length); if (d.length !== 32 || v.getUint32(0, true) !== 0x431fd10b) return this.stall(1)
    const id = v.getUint8(8), size = v.getUint8(9), length = v.getUint32(12, true), a = v.getUint32(16, true), b = v.getUint32(20, true), at = a - 0x10000000, sizes = { 1: 1, 2: 12, 3: 8, 0x84: 8, 5: 8, 6: 0 }
    if (this.trouble.unplugAt === this.log.length) { this.present = false; this.here() }
    this.log.push([id, a, b]); if (!(id in sizes)) return this.stall(1); if (size !== sizes[id]) return this.stall(2); if (length !== (id === 5 || id === 0x84 ? b : 0)) return this.stall(3)
    if (id === 3 && (at < 0 || at + b > this.flash.length || at % 4096 || b % 4096)) throw new Error('wrong ERASE: the ROM would report success')
    if ([3, 5, 0x84].includes(id)) { if (this.xip) throw new Error('flash used before EXIT_XIP'); if (at < 0 || at + b > this.flash.length) return this.stall(4); if (at % 256) return this.stall(5) }
    if (id === 5) { this.next = { at, left: b }; return ok }
    if (id === 0x84) { this.reply.push(this.flash.slice(at, at + b)); this.next = { ack: true }; return ok }
    if (id === 3) this.flash.fill(0xff, at, at + b); if (id === 6) this.xip = false; if (id === 2) { this.rebooted = [a, b, v.getUint32(24, true)]; setTimeout(() => { this.present = false }, 5) }
    this.reply.push(new Uint8Array(0)); return ok
  }
  async transferIn(n, length) { await this.use(n, 4); if (this.halted) return { status: 'stall' }; const r = this.reply.shift(); if (!r) return new Promise(() => {}); if (r.length > length) return { status: 'babble' }; return { status: 'ok', data: new DataView(r.buffer) } }
}
