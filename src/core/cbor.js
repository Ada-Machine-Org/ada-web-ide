// SPDX-License-Identifier: AGPL-3.0-or-later
// Values as CBOR (RFC 8949) for the Ada modules, only the part of it that ada/common/cbor.ads describes: one form for each value.
// What encode takes is what JSON.stringify takes, with the same result on the other side: members that are undefined are left out,
// undefined in an array, NaN and infinity become null, -0 becomes 0, half a surrogate pair becomes U+FFFD.
// The differences: toJSON is not called, and what JSON leaves out or refuses (functions, symbols, BigInt) is a TypeError.

const enc = new TextEncoder(), dec = new TextDecoder('utf-8', { ignoreBOM: true }), KEPT = 2 ** 20
let buf = new Uint8Array(2 ** 16), view = new DataView(buf.buffer), at = 0

function room(n) {
  if (at + n <= buf.length) return
  const b = new Uint8Array(Math.max(2 * buf.length, at + n)); b.set(buf.subarray(0, at)); buf = b; view = new DataView(b.buffer)
}
function head(major, n) {
  room(9); const m = major << 5
  if (n < 24) buf[at++] = m | n
  else if (n < 2 ** 8) { buf[at++] = m | 24; buf[at++] = n }
  else if (n < 2 ** 16) { buf[at++] = m | 25; view.setUint16(at, n); at += 2 }
  else if (n < 2 ** 32) { buf[at++] = m | 26; view.setUint32(at, n); at += 4 }
  else { buf[at++] = m | 27; view.setBigUint64(at, BigInt(n)); at += 8 }
}
function text(s) {
  const n = s.length
  if (n < 24) {      // names and other short words, nearly always ASCII: faster than the encoder
    room(24); let i = 0, c; for (; i < n && (c = s.charCodeAt(i)) < 128; i++) buf[at + 1 + i] = c
    if (i === n) { buf[at] = 0x60 | n; at += n + 1; return }
  }
  // The length in bytes is known only afterwards. The text is written where it probably belongs, and moved if that was wrong.
  room(3 * n + 9); const size = n => n < 24 ? 1 : n < 2 ** 8 ? 2 : n < 2 ** 16 ? 3 : 5, from = at + size(n), { written } = enc.encodeInto(s, buf.subarray(from)), to = at + size(written)
  if (to !== from) buf.copyWithin(to, from, from + written)
  head(3, written); at += written
}
function put(x) {
  if (typeof x === 'string') return text(x)
  if (typeof x === 'number') {
    if (Number.isSafeInteger(x)) return x < 0 ? head(1, -1 - x) : head(0, x)
    if (Number.isFinite(x)) { room(9); buf[at++] = 0xfb; view.setFloat64(at, x); at += 8; return }
  } else if (Array.isArray(x)) { head(4, x.length); for (let i = 0; i < x.length; i++) put(x[i]); return }
  else if (typeof x === 'object' && x) { const names = Object.keys(x).filter(k => x[k] !== undefined); head(5, names.length); for (const k of names) { text(k); put(x[k]) } return }
  else if (x != null && typeof x !== 'boolean') throw new TypeError(`a ${typeof x} cannot be passed to an Ada module`)
  room(1); buf[at++] = x === true ? 0xf5 : x === false ? 0xf4 : 0xf6
}
/** The bytes of a value. They are valid until the next call: copy what is needed longer. */
export function encode(value) {
  if (buf.length > KEPT) { buf = new Uint8Array(2 ** 16); view = new DataView(buf.buffer) }
  at = 0; put(value); return buf.subarray(0, at)
}

/** The value that these bytes hold. An Error if they are cut off, hold anything else or something after it. */
export function decode(b) {
  const v = new DataView(b.buffer, b.byteOffset, b.length); let p = 0
  const wrong = () => { throw new Error(`malformed CBOR at ${p}`) }
  const argument = low => {
    if (low < 24) return low
    if (low === 24) return v.getUint8(p++)
    if (low === 25) { p += 2; return v.getUint16(p - 2) }
    if (low === 26) { p += 4; return v.getUint32(p - 4) }
    if (low === 27) { p += 8; return Number(v.getBigUint64(p - 8)) }
    return wrong()
  }
  const words = n => {
    if (n > b.length - p) wrong()
    if (n < 24) { let s = '', i = 0, c; for (; i < n && (c = b[p + i]) < 128; i++) s += String.fromCharCode(c); if (i === n) { p += n; return s } }
    p += n; return dec.decode(b.subarray(p - n, p))
  }
  const any = () => {
    const first = v.getUint8(p++), low = first & 31
    switch (first >> 5) {
      case 0: return argument(low)
      case 1: return -1 - argument(low)
      case 3: return words(argument(low))
      case 4: { const n = argument(low); if (n > b.length - p) wrong(); const r = new Array(n); for (let i = 0; i < n; i++) r[i] = any(); return r }
      case 5: {
        const r = {}
        for (let n = argument(low); n > 0; n--) {
          const h = v.getUint8(p++); if (h >> 5 !== 3) wrong(); const k = words(argument(h & 31)), x = any()
          if (k === '__proto__') Object.defineProperty(r, k, { value: x, enumerable: true, configurable: true, writable: true }); else r[k] = x
        }
        return r
      }
      case 7: if (first === 0xf6) return null; if (first === 0xf5) return true; if (first === 0xf4) return false; if (first === 0xfb) { p += 8; return v.getFloat64(p - 8) }
    }
    return wrong()
  }
  const r = any(); if (p !== b.length) wrong(); return r
}
