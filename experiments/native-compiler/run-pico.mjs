// SPDX-License-Identifier: AGPL-3.0-or-later
// The sensor model is a port of ada-machine/ada-machine-spikes/sim/rp2040/bme280-chip.c, Apache-2.0 WITH LLVM-exception.
// Runs a Pico image in rp2040js with a simulated BME280 on I2C0. Starts at boot2, so the boot ROM's own checks are not covered.
// WORK=... node run-pico.mjs image.elf serial-output [chip id] [simulated seconds]
import fs from 'node:fs'
import { createRequire } from 'node:module'
const { Simulator } = createRequire(process.env.WORK + '/rp/')('rp2040js')
const [elf, out, id = '0x60', secs = '10'] = process.argv.slice(2)
const segs = f => { const b = fs.readFileSync(f), o = b.readUInt32LE(28), n = b.readUInt16LE(44), z = b.readUInt16LE(42); return Array.from({ length: n }, (_, i) => o + i * z).filter(p => b.readUInt32LE(p) === 1 && b.readUInt32LE(p + 16)).map(p => ({ pa: b.readUInt32LE(p + 12), data: b.subarray(b.readUInt32LE(p + 4), b.readUInt32LE(p + 4) + b.readUInt32LE(p + 16)) })) }
const sim = new Simulator(), mcu = sim.rp2040
const rom = Buffer.alloc(16384); for (const s of segs(process.env.WORK + '/dl/b1.elf')) if (s.pa < 16384) s.data.copy(rom, s.pa)
mcu.loadBootrom(new Uint32Array(rom.buffer, rom.byteOffset, 4096))
for (const s of segs(elf)) { if (s.pa < 0x10000000 || s.pa >= 0x20000000) throw new Error('segment at ' + s.pa.toString(16)); mcu.flash.set(s.data, s.pa - 0x10000000) }
const R = new Uint8Array(256), le = (a, v) => { R[a] = v; R[a + 1] = v >> 8 }
;[27504, 26435, -1000, 36477, -10685, 3024, 2855, 140, -7, 15500, -14600, 6000].forEach((v, i) => le(0x88 + 2 * i, v))
R[0xD0] = +id; R[0xA1] = 75; le(0xE1, 362); R[0xE4] = 333 >> 4; R[0xE5] = 333 & 15; R[0xE7] = 30
const p = 415148 << 4, t = 519888 << 4; R.set([p >> 16, p >> 8, p, t >> 16, t >> 8, t, 25000 >> 8, 25000], 0xF7)
let ptr = 0, first = false, data = false, reads = 0
const bus = mcu.i2c[0]
bus.onStart = () => bus.completeStart(); bus.onStop = () => bus.completeStop()
bus.onConnect = (a, mode) => { if (mode === 0) { first = true; data = false } bus.completeConnect(a === 0x76) }
bus.onWriteByte = v => { if (first) { first = false; ptr = v; data = true } else if (data) { if ([0xF2, 0xF4, 0xF5].includes(ptr)) R[ptr] = v; data = false } else { ptr = v; data = true } bus.completeWrite(true) }
bus.onReadByte = () => { reads++; bus.completeRead(R[ptr]); ptr = (ptr + 1) & 255 }
const bytes = []; let verdict = false
mcu.uart[0].onByte = b => { bytes.push(b); if (b === 10 && Buffer.from(bytes).includes('ADA-MACHINE-TEST:')) verdict = true }
const warn = new Map(); mcu.logger = { debug() {}, info() {}, warn: (c, m) => warn.size < 50 && warn.set(c + ': ' + m, (warn.get(c + ': ' + m) || 0) + 1), error: (c, m) => warn.set('E ' + c + ': ' + m, 1) }
let led = 0; const times = []; mcu.gpio[25].addListener(() => { led++; times.push((sim.clock.nanos / 1e9).toFixed(2)) })
// The chip holds its peripherals in reset until the program releases them; rp2040js does not. Accesses before that have no effect.
// The boot ROM releases only IO_QSPI, PADS_QSPI and TIMER (pico-bootrom-rp2040, main); version B2 also PADS_BANK0, which programs cannot count on.
const BIT = { 0x4004c: 0, 0x40030: 1, 0x50000: 2, 0x40044: 3, 0x40048: 4, 0x40014: 5, 0x40018: 6, 0x4001c: 8, 0x40020: 9, 0x50200: 10, 0x50300: 11, 0x40028: 12, 0x4002c: 13, 0x40050: 14, 0x4005c: 15, 0x4003c: 16, 0x40040: 17, 0x40004: 18, 0x40000: 19, 0x4006c: 20, 0x40054: 21, 0x40034: 22, 0x40038: 23, 0x50110: 24 }
const resets = mcu.peripherals[0x4000c], held = b => resets.reset >>> b & 1, lost = new Set()
resets.reset = 0x1ffffff & ~(1 << 6 | 1 << 9 | 1 << 21); Object.defineProperty(resets, 'reset_done', { get: () => ~resets.reset & 0x1ffffff })
for (const [at, bit] of Object.entries(BIT)) {
  const x = mcu.peripherals[at], read = x.readUint32.bind(x), write = x.writeUint32Atomic.bind(x)
  x.readUint32 = o => held(bit) ? (lost.add(x.name), 0) : read(o); x.writeUint32Atomic = (o, v, t) => held(bit) ? lost.add(x.name) : write(o, v, t)
}
mcu.core.PC = 0x10000000
const wall = Date.now(); let steps = 0
while (sim.clock.nanos < +secs * 1e9 && !verdict && Date.now() - wall < 60000) {
  for (let i = 0; i < 1e4; i++) { if (mcu.core.waiting) { const n = sim.clock.nanosToNextAlarm; sim.clock.tick(n > 0 ? n : 1000) } else sim.clock.tick(mcu.core.executeInstruction() * 1e9 / mcu.clkSys); steps++ }
}
fs.writeFileSync(out, Buffer.from(bytes))
console.error(`${steps} steps, ${(sim.clock.nanos / 1e9).toFixed(3)} s simulated, clk_sys ${mcu.clkSys}, pc ${mcu.core.PC.toString(16)}, ${reads} sensor reads, ${led} LED changes, ${bytes.length} bytes`); if (lost.size) console.error('E used while held in reset: ' + [...lost].join(', ')); if (process.env.LED_TIMES) console.error('LED at ' + times.join(' ')); for (const [k, n] of [...warn].slice(0, 6)) console.error('  ', n, k)
