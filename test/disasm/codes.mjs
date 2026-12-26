// SPDX-License-Identifier: AGPL-3.0-or-later
// The codes the decoder is tested with, as bytes: every one with 16 bits, and a choice of those with 32.

import { createHash } from 'node:crypto'

/** The same numbers in every run. */
export function random(seed) { let x = seed >>> 0; return () => { x ^= x << 13; x >>>= 0; x ^= x >>> 17; x ^= x << 5; return x >>>= 0 } }
const bytes = (list, size) => { const b = Buffer.alloc(list.length * size); list.forEach((x, i) => size === 2 ? b.writeUInt16LE(x, 2 * i) : b.writeUInt32LE(x >>> 0, 4 * i)); return b }

/** Every 16-bit code, each with a second half behind it, so that also what turns out to have four bytes ends before the next one. The halves are instructions of their own, without effect on the first code. */
export const SECOND = { thumb: 0xbf00, avr: 0x0100, risc_v: 0x0001 }
export const all16 = kind => bytes(Array.from({ length: 0x20000 }, (_, i) => i & 1 ? SECOND[kind] : i >> 1), 2)

/** 32-bit codes, first half first. For Thumb and RISC-V each field gets its edges and some values between; then come as many at random as `many`. */
export function codes32(kind, many, seed = 1) {
  const r = random(seed), l = [], pick = a => a[r() % a.length]
  if (kind === 'thumb') {
    const both = (a, b) => l.push((b << 16 | a) >>> 0)
    for (let a = 0xe800; a < 0x10000; a++) for (const b of [0, 0x8000, 0xd000, 0xf800, 0xffff, r() & 0xffff, 0x8000 | r() & 0xfff, 0xd000 | r() & 0x2fff]) both(a, b)
    for (const a of [0xf000, 0xf001, 0xf3ff, 0xf400, 0xf7ff, 0xf555]) for (let b = 0; b < 0x10000; b += 3) both(a, b)
    for (const a of [0xf380, 0xf38d, 0xf391, 0xf39f, 0xf3e0, 0xf3ef, 0xf3ff]) for (let b = 0x8000; b < 0xb000; b++) both(a, b)
    for (const a of [0xf3bf, 0xf3af]) for (let b = 0; b < 0x10000; b++) both(a, b)
    for (let i = 0; i < many; i++) l.push(((r() & 0xffff) << 16 | 0xe800 + r() % 0x1800) >>> 0)
  } else if (kind === 'avr') {
    for (let a = 0; a < 32; a++) for (const op of [0x9000, 0x9200]) for (const k of [0, 0x5f, 0x60, 0x100, 0x8ff, 0xffff]) l.push((k << 16 | op | a << 4) >>> 0)
    for (let a = 0; a < 0x400; a++) if ((a & 0xe) >= 0xc) for (const k of [0, 1, 0x3fff, 0xffff]) l.push((k << 16 | 0x9400 | (a & 0x1ff)) >>> 0)
    for (let i = 0; i < many; i++) l.push(((r() & 0xffff) << 16 | pick([0x9000 | (r() & 0x1f0), 0x9200 | (r() & 0x1f0), 0x940c | (r() & 0x1f3)])) >>> 0)
  } else {
    const R = [0, 1, 2, 5, 8, 10, 31]
    for (let op = 3; op < 128; op += 4) for (let f3 = 0; f3 < 8; f3++) for (let f7 = 0; f7 < 128; f7++) for (const [d, a, b] of [[0, 0, 0], [0, 5, 0], [5, 0, 0], [5, 0, 5], [0, 0, 5], [1, 5, 6], [5, 5, 5], [0, 1, 0], [1, 0, 0], [1, 1, 0], [pick(R), pick(R), pick(R)], [r() & 31, r() & 31, r() & 31]]) l.push((op | d << 7 | f3 << 12 | a << 15 | b << 20 | f7 << 25) >>> 0)
    for (let c = 0; c < 4096; c++) for (let f = 0; f < 8; f++) for (const [d, a] of [[0, 0], [0, 5], [5, 0], [7, 9]]) l.push((0x73 | d << 7 | f << 12 | a << 15 | c << 20) >>> 0)
    for (let c = 0; c < 4096; c++) l.push((0x0f | c << 20) >>> 0, (0x100f | c << 20) >>> 0, (0x67 | c << 20 | 1 << 15) >>> 0, (0x13 | c << 20 | 5 << 15 | 1 << 7) >>> 0)
    for (let i = 0; i < many; i++) l.push((r() & ~3 | 3) >>> 0)
    for (let i = 0; i < many; i++) l.push((r() & ~0x7f | pick([0x03, 0x0f, 0x13, 0x17, 0x23, 0x33, 0x37, 0x63, 0x67, 0x6f, 0x73])) >>> 0)
  }
  return bytes(l, 4)
}

/** The lists of test/disasm.test.mjs. Smaller than those of check.mjs, for the time it takes. */
export const lists = kind => ({ short: all16(kind), long: codes32(kind, 20000) })
/** The text for every fourth byte of a list, where each code begins; '-' if none begins there. at: address -> text */
export const texts = (code, base, at) => Array.from({ length: code.length / 4 }, (_, i) => at(base + 4 * i) ?? '-')
/** One short sum for each 1024 texts, so that a difference can be found without the whole text. */
export const BLOCK = 1024
export const sums = l => Array.from({ length: Math.ceil(l.length / BLOCK) }, (_, i) => createHash('sha256').update(l.slice(i * BLOCK, (i + 1) * BLOCK).join('\n')).digest('hex').slice(0, 10))
