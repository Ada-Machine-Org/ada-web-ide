// SPDX-License-Identifier: AGPL-3.0-or-later
// Boards that answer at random: mostly as they should, sometimes late, damaged, in pieces, twice or not at all. What the Ada modules esp and devices
// make of it is written down, so that two versions of them can be compared. test/random-boards.test.mjs compares with test/reference/boards.json.
// Usage: node test/random-boards.mjs FOLDER [ROUNDS]   compares the modules here with those of another checkout, call by call
//        node test/random-boards.mjs write             writes test/reference/boards.json anew, after a change that is meant to be one
import fs from 'node:fs'
import { createHash } from 'node:crypto'
import { pathToFileURL, fileURLToPath } from 'node:url'
import path from 'node:path'

/** Random numbers that are the same for the same seed. below(n): 0 .. n - 1; one(n): true once in n times. */
export function dice(seed) {
  let s = seed * 2654435761 >>> 0 || 1
  const next = () => { s ^= s << 13; s >>>= 0; s ^= s >>> 17; s ^= s << 5; s >>>= 0; return s }
  const below = n => next() % n, one = n => below(n) === 0, pick = l => l[below(l.length)], bytes = n => Uint8Array.from({ length: n }, () => next() >>> 11 & 255)
  return { below, one, pick, bytes }
}
const u32 = (b, i) => (b[i] | b[i + 1] << 8 | b[i + 2] << 16 | b[i + 3] << 24) >>> 0, le = (n, size = 4) => Array.from({ length: size }, (_, i) => Math.floor(n / 2 ** (8 * i)) & 255)
/** A call. What a failed check says is not compared: it names lines of the source. */
const exchange = (m, log, name, args, data) => {
  let r; try { r = m.exchange(name, args, data) } catch (e) { r = { value: { raised: e.name.split('.').pop(), text: e.name === 'CONSTRAINT_ERROR' ? '' : e.message }, data: [] } }
  log(name, args, r.value, Buffer.from(r.data).toString('base64')); return r
}
/** Damages, repeats or shortens an answer once in a while. */
const spoil = (d, a, often) => {
  if (!d.one(often)) return a
  const b = [...a]; switch (d.below(6)) {
    case 0: b[d.below(b.length || 1)] = d.below(256); return b
    case 1: return b.slice(0, d.below(b.length + 1))
    case 2: return [...b, ...b]
    case 3: return [...d.bytes(d.below(300)), ...b]
    case 4: b.splice(d.below(b.length || 1), 1); return b
    default: return [...b, ...d.bytes(d.below(20))]
  }
}

/** One byte is another one, once in a while: what is compared at the end differs. */
const flip = (d, a, often) => { const b = Uint8Array.from(a); if (b.length && often < 1e6 && d.one(5)) b[d.below(b.length)] ^= 1 + d.below(255); return b }

export const boards = {
  /** The loader of an ESP32-C3. */
  esp(m, d, log) {
    const size = d.pick([64, 65, 1000, 1024, 4095, 4096, 4097, 5120, 9000, 30000]), image = d.bytes(size), often = d.pick([1e9, 60, 20, 6, 2]), usb = d.one(2); image[0] = 0xe9
    let r = exchange(m, log, 'start', { usb }, image), calls = 0
    const right = f => {
      const op = f[1], x = f.slice(8); if (op === 0x14) return [...(d.one(30) ? d.bytes(d.below(30)) : [d.one(40) ? 1 : 0, 0, 0, 0, d.one(40) ? 7 : 0, 0, 0, 0, 0, 0, 0, 0, d.one(20) ? d.below(18) : 5, 0, 0, 0, 3, 0, 0, 0])]
      if (op !== 0x13) return []
      return [...createHash('md5').update(flip(d, image.subarray(u32(x, 0), u32(x, 0) + u32(x, 4)), often)).digest('hex')].map(c => c.charCodeAt(0))
    }
    while (r.value.state === 'go' && calls++ < 600) {
      let got = []
      if (r.data.length) {
        const f = []; let esc = false; for (const b of r.data.slice(1, -1)) if (b === 0xdb) esc = true; else { f.push(esc ? b === 0xdc ? 0xc0 : 0xdb : b); esc = false }
        const data = right(f), bad = d.one(often) ? d.pick([5, 6, 7, 8, 9, 77]) : 0, status = d.one(often) ? [bad ? 1 : 0, bad] : [bad ? 1 : 0, bad, 0, 0], n = data.length + status.length
        got = [0xc0, ...spoil(d, [1, f[1], n & 255, n >> 8, ...d.bytes(4), ...data, ...status], often).flatMap(x => x === 0xc0 ? [0xdb, 0xdc] : x === 0xdb ? [0xdb, 0xdd] : [x]), 0xc0]
        if (d.one(often)) got = d.pick([[], [...d.bytes(5000)], [...got, ...got]])
      } else if (r.value.step === 'Start') got = [...Buffer.from(d.pick(['', 'noise', 'load\r\nentry 0x4038', 'waiting for download', 'x'.repeat(5000)]))]
      got = spoil(d, got, often)
      do {                                                                                  // in portions
        const n = d.one(3) ? got.length : Math.min(got.length, d.one(often) ? 0 : 1 + d.below(got.length)), part = got.slice(0, n); got = got.slice(n)
        r = exchange(m, log, 'next', { ms: d.one(often) ? d.below(6000) : d.below(3), gone: d.one(often * 20) }, Uint8Array.from(part)); if (r.data.length || r.value.state !== 'go') break
      } while (got.length && !d.one(200))
    }
    while (r.value.state === 'go') r = exchange(m, log, 'next', { ms: 2000, gone: true })
    exchange(m, log, 'next', { ms: 1 })                                                      // an error if the upload has ended
  },
  /** ELF files that are more or less right. */
  image(m, d, log) {
    const n = d.pick([0, 1, 1, 2, 3, 16, 17]), segs = Array.from({ length: n }, () => [d.pick([0x40380000, 0x3fc80000, 0x403cadf0, 0x3fccad00]) + 4 * d.below(20), d.bytes(d.below(200))]), at = 52 + 40 * n
    const b = [0x7f, 0x45, 0x4c, 0x46, 1, 1, 1, ...Array(9).fill(0), 2, 0, 243, 0, 1, 0, 0, 0, ...le(0x40380000), ...le(0), ...le(52), ...Array(10).fill(0), 40, 0, n, 0, 0, 0]; let p = at
    for (const [a, x] of segs) { b.push(...[0, d.one(12) ? 8 : 1, d.one(12) ? 1 : 6, a, p, x.length, 0, 0, 4, 0].flatMap(v => le(v))); p += x.length } for (const [, x] of segs) b.push(...x)
    const e = Uint8Array.from(b), v = new DataView(e.buffer)
    for (let i = d.pick([0, 0, 1, 2]); i; i--) {
      const h = 52 + 40 * d.below(n || 1), field = d.pick([32, h + 4, h + 8, h + 12, h + 16, h + 20]); if (d.one(3)) v.setUint16(d.pick([46, 48]), d.pick([0, 1, 4, 39, 41, 1000, 65535]), true)
      else if (field + 4 <= e.length) v.setUint32(field, d.pick([0, 1, 2, 3, 52, e.length - 1, e.length, 0x7ffffffc, 0x7fffffff, 0x80000000, 0xfffffff0, 0xfffffffc, 0xffffffff, d.below(2 ** 31)]), true)
      else if (e.length) e[d.below(e.length)] = d.below(256)
    }
    exchange(m, log, 'image', null, d.one(10) ? e.slice(0, d.below(e.length + 1)) : e)
  },
  /** The bootloader of an Uno. */
  stk500(m, d, log) {
    const size = d.pick([0, 1, 128, 129, 600, 1000, 30000, 30720, 30721, 32256, 32257]), often = d.pick([1e9, 200, 60, 20, 5, 2]), old = d.one(3), flash = new Map(), chip = d.one(15) ? [...d.bytes(3)] : [0x1e, 0x95, 0x0f]
    const { value: id } = exchange(m, log, 'stk500.start', null, d.bytes(size)); let event = 'start', data, at = 0, baud = 0, calls = 0
    for (;;) {
      const { value: v, data: out } = exchange(m, log, 'stk500.next', { id, event }, data); event = 'quiet'; data = undefined; if (v.error || v.done || v.raised || calls++ > 3000) break
      if (v.baud) baud = v.baud; let got = []
      if (out.length && baud === (old ? 57600 : 115200)) {
        const c = String.fromCharCode(out[0]); if (c === 'U') at = out[1] + 256 * out[2]; if (c === 'd') flash.set(at, out.slice(4, 132))
        got = [0x14, ...c === 'u' ? chip : c === 't' ? flip(d, flash.get(at) ?? new Uint8Array(128), d.one(20) ? often : 1e9) : [], 0x10]; if (d.one(often)) got = d.pick([[], [0x15], [...d.bytes(400)], [0x14], [0x14, 0x10, 0x14, 0x10]]); got = spoil(d, got, often)
      }
      if (!v.wait) continue
      if (got.length) {                                                                     // in portions, the last one is taken by the next round
        while (got.length > 1 && d.one(2)) { const n = 1 + d.below(got.length - 1), r = exchange(m, log, 'stk500.next', { id, event: 'data' }, Uint8Array.from(got.slice(0, n))); got = got.slice(n); if (r.data.length || !r.value.wait) { got = null; if (r.value.baud) baud = r.value.baud; break } }
        if (got) { event = 'data'; data = Uint8Array.from(got) }
      } else if (d.one(often)) { event = 'data'; data = d.bytes(d.below(9)) }
    }
    exchange(m, log, 'stk500.end', { id })
  },
  /** The bootloader of a Pico. */
  picoboot(m, d, log) {
    const size = d.pick([0, 1, 255, 256, 4095, 4096, 4097, 9000, 20000]), often = d.pick([1e9, 60, 20, 6, 2]), image = d.bytes(size), room = d.one(10) ? 4096 : 2 ** 21
    const { value: id } = exchange(m, log, 'picoboot.start', { room }, image); let event = 'start', message, data, read = null, calls = 0
    for (;;) {
      const { value: v, data: out } = exchange(m, log, 'picoboot.next', { id, event, message }, data); data = message = undefined; if (v.do === 'error' || v.do === 'done' || v.raised || calls++ > 500) break
      event = d.one(often) ? d.pick(['stall', 'silent', 'gone']) : 'ok'; if (event === 'gone') message = d.pick([undefined, '', '.', 'The device was disconnected.', 'Größe'])
      if (v.do === 'out' && out.length === 32) read = out[8] === 0x84 ? [u32(out, 16) - 0x10000000, u32(out, 20)] : null
      if (v.do === 'status') data = d.one(4) ? d.bytes(d.below(20)) : Uint8Array.from([1, 0, 0, 0, d.below(11), 0, 0, 0, ...Array(8).fill(0)])
      if (v.do === 'in' && event === 'ok' && read && v.length !== 64) { const part = new Uint8Array(read[1]).fill(255); part.set(image.subarray(read[0], read[0] + read[1])); data = Uint8Array.from(spoil(d, flip(d, part, often), often)) }
    }
    exchange(m, log, 'picoboot.end', { id })
  },
  /** A program that reports events, text and noise. */
  monitor(m, d, log) {
    const known = [1, 0x1000, 0x1001, 513].slice(0, d.below(5)), often = d.pick([1e9, 30, 8, 2]), mode = d.pick(['events', 'events', 'events', 'text', 'hex'])
    const { value: id } = exchange(m, log, 'monitor.start', { mode, known, crates: d.one(2) ? ['bme280'] : [] }); let s = []
    const piece = () => {
      const k = d.below(often > 1e6 ? 20 : 24), v = d.pick([0, 1, 2, 256, 2500, 70000, 2 ** 31, 2 ** 32 - 1, 2 ** 32 - 500]), n = d.pick([...known, 1, 2, 3, 0x1000, 0x7fff])
      if (k < 17) return [d.one(9) ? d.below(5) : 2, n >> 8, n & 255, ...le(v).reverse()]
      if (k < 20) return [...Buffer.from(d.pick(['PASS\r\n', '21 °C\n', '\n', '\r\n', 'a\tb', '𝄞€ä\n', 'long '.repeat(d.below(80))]))]
      return [...d.bytes(d.below(d.one(9) ? 400 : 12))]
    }
    for (let i = 0; i < 150; i++) s.push(...spoil(d, piece(), often))
    if (d.one(8)) while (s.length < 20000) s = s.concat(s)
    const most = d.pick([1, 3, 8, 64, 300, 30000])
    for (let i = 0; i < s.length;) { const n = d.below(most + 1), quiet = d.one(often) ? d.pick([49, 50, 399, 400, 1e6, -5]) : d.below(20); exchange(m, log, 'monitor.feed', { id, quiet }, Uint8Array.from(s.slice(i, i + n))); i += n || (most === 1 ? 0 : 1) }
    exchange(m, log, 'monitor.feed', { id, quiet: 500 }); exchange(m, log, 'monitor.end', { id })
  },
}
const module = { esp: 'esp', image: 'esp', stk500: 'devices', picoboot: 'devices', monitor: 'devices' }
const plain = v => JSON.stringify(v, (_, x) => x && typeof x === 'object' && !Array.isArray(x) ? Object.fromEntries(Object.entries(x).sort(([a], [b]) => a < b ? -1 : 1)) : x)

/** What happened with these seeds: a hash of all calls and answers. each: called with every line of it. */
export async function transcript(load, kind, from, rounds, each = () => {}) {
  const m = await load(module[kind]), h = createHash('sha256'); let ids = 0
  for (let seed = from; seed < from + rounds; seed++) boards[kind](m, dice(seed), (name, args, value, data) => {
    if (name.endsWith('.start')) { ids = value; value = 'id' }                              // numbers go on from upload to upload
    const line = `${seed} ${name} ${plain({ ...args, id: undefined })} ${plain(value)} ${data}\n`; h.update(line); each(line)
  })
  return h.digest('hex')
}
export const ROUNDS = { esp: 60, image: 400, stk500: 60, picoboot: 100, monitor: 40 }
export const REFERENCE = new URL('reference/boards.json', import.meta.url)

if (process.argv[1] && fs.realpathSync(process.argv[1]) === fileURLToPath(import.meta.url)) {
  const { load } = await import('../src/core/ada.js'), [, , what, rounds = 1000] = process.argv
  if (!what) { console.error('usage: node test/random-boards.mjs write | FOLDER [ROUNDS]'); process.exitCode = 2 } else if (what === 'write') {
    const all = {}; for (const [kind, n] of Object.entries(ROUNDS)) all[kind] = await transcript(load, kind, 1, n)
    fs.writeFileSync(REFERENCE, JSON.stringify(all, null, 2) + '\n')
  } else {
    const other = (await import(pathToFileURL(path.resolve(what, 'src/core/ada.js')))).load
    for (const kind of Object.keys(boards)) {
      const lines = []; let i = 0, calls = 0; const seen = new Map()
      for (let seed = 1; seed <= +rounds; seed++) {
        lines.length = i = 0; await transcript(other, kind, seed, 1, l => lines.push(l))
        await transcript(load, kind, seed, 1, l => { calls++; if (l !== lines[i++]) { console.error(`${kind}: different\nother: ${lines[i - 1]}here:  ${l}`); process.exit(1) } })
        if (i !== lines.length) { console.error(`${kind}: fewer calls with seed ${seed}`); process.exit(1) }
        const end = (lines.at(-2) ?? lines.at(-1)).match(/"(?:title|raised|do|state)":"[^"]*"|"done":true/g)?.at(-1) ?? 'more'; seen.set(end, (seen.get(end) ?? 0) + 1)
      }
      console.log(`${kind}: ${rounds} rounds, ${calls} calls, all the same. Ends:`, Object.fromEntries(seen))
    }
  }
}
