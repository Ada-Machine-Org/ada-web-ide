// SPDX-License-Identifier: AGPL-3.0-or-later
// A pretended ESP32-C3 behind a Web Serial port, for tests in Node and in the browser: as much of its ROM loader as an upload needs.
// experiments/esp32c3 does the same with the real ROM in an emulator.
const le = n => [0, 8, 16, 24].map(s => n >>> s & 255), word = (b, i) => (b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24) >>> 0
export function md5(d) {
  const K = Array.from({ length: 64 }, (_, i) => Math.floor(2 ** 32 * Math.abs(Math.sin(i + 1)))), S = [[7, 12, 17, 22], [5, 9, 14, 20], [4, 11, 16, 23], [6, 10, 15, 21]], m = new Uint8Array((d.length + 72 >> 6) << 6); m.set(d); m[d.length] = 128; m.set(le(d.length * 8), m.length - 8)
  let h = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476]
  for (let p = 0; p < m.length; p += 64) {
    let [a, b, c, e] = h
    for (let i = 0; i < 64; i++) { const r = i >> 4, [f, g] = [[b & c | ~b & e, i], [e & b | ~e & c, 5 * i + 1], [b ^ c ^ e, 3 * i + 5], [c ^ (b | ~e), 7 * i]][r], x = a + f + K[i] + word(m, p + 4 * (g % 16)) | 0, s = S[r][i % 4]; [a, e, c, b] = [e, c, b, b + (x << s | x >>> 32 - s) | 0] }
    h = [a, b, c, e].map((x, i) => x + h[i] | 0)
  }
  return h.flatMap(le).map(x => x.toString(16).padStart(2, '0')).join('')
}

export class FakeEsp {
  /** trouble: 'silent', 'chip', 'locked', 'damaged', 'noisy' (one block arrives damaged), 'unplugged', 'busy', 'quiet' (says nothing after the restart), 'broken' (another fault of the port). usb: the port in the chip, else an adapter. */
  constructor(trouble, { usb = true, size = 65536 } = {}) { this.trouble = trouble; this.usb = usb; this.flash = new Uint8Array(size).fill(7); this.connected = true; this.asked = []; this.opened = 0; this.mode = 'program'; this.lines = [] }
  getInfo() { return this.usb ? { usbVendorId: 0x303a, usbProductId: 0x1001 } : { usbVendorId: 0x10c4, usbProductId: 0xea60 } }
  async open(o) {
    if (this.trouble === 'busy') throw Object.assign(new Error('Failed to open serial port.'), { name: 'NetworkError' })
    this.speed = o.baudRate; this.opened++; this.frame = null; this.readable = new ReadableStream({ start: c => { this.out = c } }); this.writable = new WritableStream({ write: d => { if (!this.connected) throw new Error('The device has been lost.'); for (const b of d) this.take(b) } })
  }
  async close() { if (this.readable?.locked || this.writable?.locked) throw new TypeError('a stream is still in use'); this.readable = this.writable = null; this.opened-- }
  async setSignals({ dataTerminalReady: dtr, requestToSend: rts }) {
    if (!this.connected) throw new Error('The device has been lost.')
    this.lines.push([dtr, rts]); const reset = rts && !dtr, was = this.held; this.held = reset
    if (!this.usb) { if (was && !reset) this.reset(dtr) } else { if (!rts) this.flag = dtr; if (reset && !was) this.reset(this.flag) }
  }
  reset(download) { this.mode = download ? 'loader' : 'program'; this.synced = false; if (this.trouble === 'silent' || this.trouble === 'quiet' && !download) return; this.say(download ? 'boot:0x5 (DOWNLOAD(USB/UART0/1))\r\nwaiting for download\r\n' : this.flash[0] === 0xe9 ? 'load:0x40380100,len:0x1d0\r\nentry 0x40380100\r\n' : 'invalid header: 0xffffffff\r\n') }
  say(s) { this.out?.enqueue(typeof s === 'string' ? new TextEncoder().encode(s) : Uint8Array.from(s)) }
  take(b) {
    if (this.mode !== 'loader' || this.trouble === 'silent') return
    if (b === 0xc0) { if (this.frame?.length) { const f = this.frame; this.frame = null; this.command(f) } else this.frame = []; return }
    if (!this.frame) return
    if (b === 0xdb) this.esc = true; else { this.frame.push(this.esc ? b === 0xdc ? 0xc0 : 0xdb : b); this.esc = false }
  }
  answer(op, data = [], bad = 0) { const f = [1, op, data.length + 4 & 255, data.length + 4 >> 8, 0, 0, 0, 0, ...data, bad ? 1 : 0, bad, 0, 0]; this.say([0xc0, ...f.flatMap(x => x === 0xc0 ? [0xdb, 0xdc] : x === 0xdb ? [0xdb, 0xdd] : [x]), 0xc0]) }
  command(f) {
    const op = f[1], d = f.slice(8), at = word(d, 4); this.asked.push(op); if (f[0] || d.length !== (f[2] | f[3] << 8)) return this.answer(op, [], 5)
    if (op === 8) { this.synced = true; for (let i = 0; i < 8; i++) this.answer(op); return }
    if (!this.synced) return
    if (op === 0x14) return this.answer(op, [...le(this.trouble === 'locked' ? 1 : 0), 0, 0, 0, 0, 0, 0, 0, 0, ...le(this.trouble === 'chip' ? 9 : 5), ...le(3)])
    if (op === 2) { this.at = word(d, 12); this.left = at; this.flash.fill(255, this.at, this.at + word(d, 0)); return this.answer(op) }
    if (op === 3) {
      const sum = d.slice(16).reduce((s, x) => s ^ x, 0xef), noise = this.trouble === 'noisy' && at === 1 && !this.noise++; if (sum !== f[4] || noise) return this.answer(op, [], 7)
      if (this.trouble === 'unplugged' && at === 2) { this.connected = false; this.out.error(new Error('The device has been lost.')); this.readable = null; return }
      this.flash.set(d.slice(16), this.at + at * 1024); if (this.trouble === 'damaged') this.flash[this.at + 5] ^= 1; return this.answer(op)
    }
    if (op === 0x13) return this.answer(op, [...md5(this.flash.slice(word(d, 0), word(d, 0) + at))].map(c => c.charCodeAt(0)))
    this.answer(op, [], [9, 0x0b, 0x0d].includes(op) ? 0 : 5)
  }
  noise = 0
}
