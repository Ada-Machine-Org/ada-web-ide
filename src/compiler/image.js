// SPDX-License-Identifier: AGPL-3.0-or-later
// What objcopy and elf2uf2 do elsewhere: an ELF file to the bytes in flash, and to files a person can flash.

/** Loadable parts of a 32-bit little-endian ELF file, in the order of their flash addresses. */
export function segments(elf) {
  const v = new DataView(elf.buffer, elf.byteOffset, elf.byteLength), off = v.getUint32(28, true), size = v.getUint16(42, true), n = v.getUint16(44, true), r = []
  for (let i = 0; i < n; i++) {
    const p = off + i * size, [type, at, vaddr, paddr, filesz, memsz] = [0, 4, 8, 12, 16, 20].map(k => v.getUint32(p + k, true))
    if (type === 1 && memsz) r.push({ vaddr, paddr, memsz, data: elf.subarray(at, at + filesz) })
  }
  return r.sort((a, b) => a.paddr - b.paddr)
}
export function flat(segs) {
  const s = segs.filter(x => x.data.length), base = s[0].paddr, end = Math.max(...s.map(x => x.paddr + x.data.length)), out = new Uint8Array(end - base)
  for (const x of s) out.set(x.data, x.paddr - base)
  return out
}
/** The boot ROM of the RP2040 runs boot2 only if this matches. */
export function checkBoot2(image) {
  let crc = 0xffffffff
  for (const b of image.subarray(0, 252)) { crc ^= b << 24; for (let i = 0; i < 8; i++) crc = crc & 0x80000000 ? (crc << 1) ^ 0x04c11db7 : crc << 1 }
  return (crc >>> 0) === new DataView(image.buffer, image.byteOffset).getUint32(252, true)
}
export function uf2(image, base = 0x10000000) {
  const n = Math.ceil(image.length / 256), out = new Uint8Array(n * 512), v = new DataView(out.buffer)
  for (let i = 0; i < n; i++) {
    [0x0a324655, 0x9e5d5157, 0x2000, base + 256 * i, 256, i, n, 0xe48bff56].forEach((x, k) => v.setUint32(512 * i + 4 * k, x, true))
    out.set(image.subarray(256 * i, 256 * i + 256), 512 * i + 32); v.setUint32(512 * i + 508, 0x0ab16f30, true)
  }
  return out
}
export function hex(image) {
  const line = b => { const s = b.reduce((a, x) => a + x, 0); return ':' + [...b, -s & 255].map(x => x.toString(16).toUpperCase().padStart(2, '0')).join('') }
  const out = []; for (let i = 0; i < image.length; i += 16) { const d = image.subarray(i, i + 16); out.push(line([d.length, i >> 8 & 255, i & 255, 0, ...d])) }
  return new TextEncoder().encode([...out, ':00000001FF', ''].join('\r\n'))
}
/** The fixed stack frames of the subprograms, [{ size, name }], largest first, from what LLVM notes with -stack-size-section. Frames whose size depends on data are not in there. */
export function stackFrames(elf) {
  const v = new DataView(elf.buffer, elf.byteOffset, elf.byteLength), off = v.getUint32(32, true), size = v.getUint16(46, true), n = v.getUint16(48, true), dec = new TextDecoder()
  const sec = Array.from({ length: n }, (_, i) => { const p = off + i * size, [name, type, , , at, len, link] = Array.from({ length: 7 }, (_, k) => v.getUint32(p + 4 * k, true)); return { name, type, at, len, link } })
  const str = (s, i) => { let e = s.at + i; while (elf[e]) e++; return dec.decode(elf.subarray(s.at + i, e)) }, names = sec[v.getUint16(50, true)], wide = v.getUint16(18, true) === 83 ? 2 : 4     // AVR has 16-bit addresses
  const l = [], tab = sec.find(s => s.type === 2), fun = new Map()
  if (tab) for (let p = tab.at; p < tab.at + tab.len; p += 16) if ((elf[p + 12] & 15) === 2) fun.set((wide === 2 ? v.getUint32(p + 4, true) : v.getUint32(p + 4, true) & ~1) >>> 0, str(sec[tab.link], v.getUint32(p, true)))   // Thumb: bit 0 is a mark
  for (const s of sec.filter(s => str(names, s.name) === '.stack_sizes')) for (let p = s.at; p < s.at + s.len;) {
    const addr = wide === 2 ? v.getUint16(p, true) : v.getUint32(p, true); p += wide
    let x = 0, k = 0, b; do { b = elf[p++]; x += (b & 127) * 2 ** k; k += 7 } while (b & 128)
    l.push({ size: x, name: fun.get(addr) || null })
  }
  return l.sort((a, b) => b.size - a.size)
}
