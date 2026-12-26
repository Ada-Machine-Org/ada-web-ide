// SPDX-License-Identifier: AGPL-3.0-or-later
// llvm-objdump, for the comparison with the decoder: how it is called, and what of its text is compared.
import fs from 'node:fs'
import os from 'node:os'
import path from 'node:path'
import { execFileSync } from 'node:child_process'

/** Processors of ada/costs/decoder.ads: machine and flags of an ELF file, options of llvm-objdump, and where the test codes stand. */
export const KINDS = {
  thumb: { machine: 40, flags: 0x5000200, mark: '$t', args: ['--triple=thumbv6m-none-eabi', '--mcpu=cortex-m0plus'], base: 0x10000000 },
  avr: { machine: 83, flags: 0x85, args: ['--mcpu=atmega328p'], base: 0 },
  risc_v: { machine: 243, flags: 1, mark: '$x', args: ['--mattr=+m,+c'], base: 0x40380000 },
}
export const kindOf = board => ({ pico: 'thumb', uno: 'avr', esp32c3: 'risc_v' })[board]
export const TOOL = process.env.LLVM_OBJDUMP || 'llvm-objdump'
export const version = () => /version (\S+)/.exec(execFileSync(TOOL, ['--version'], { encoding: 'utf8' }))[1]

/** A small ELF file with nothing but these codes, or what else is asked for. symbols: [{ name, at, info }], in .text */
export function elf(kind, code, symbols = []) {
  const { machine, flags, base } = KINDS[kind], strings = [''], syms = [Buffer.alloc(16)]
  const u32 = (...l) => { const b = Buffer.alloc(4 * l.length); l.forEach((x, i) => b.writeUInt32LE(x >>> 0, 4 * i)); return b }
  for (const s of symbols) { syms.push(Buffer.concat([u32(strings.join('\0').length + 1, base + s.at, s.size || 0), Buffer.from([s.info || 0, 0, 1, 0])])); strings.push(s.name) }
  const parts = [Buffer.alloc(0), Buffer.from(code), Buffer.concat(syms), Buffer.from(strings.join('\0') + '\0'), Buffer.from('\0.text\0.symtab\0.strtab\0.shstrtab\0')], at = []
  let end = 52; for (const p of parts) { at.push(end); end += p.length + (-p.length & 3) }
  const head = Buffer.concat([Buffer.from([0x7f, 0x45, 0x4c, 0x46, 1, 1, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, machine, 0]), u32(1, base, 0, end, flags), Buffer.from([52, 0, 32, 0, 0, 0, 40, 0, 5, 0, 4, 0])])
  const section = (name, type, flags, i, link = 0, info = 0, size = 0) => u32(name, type, flags, type === 1 ? base : 0, at[i], parts[i].length, link, info, 4, size)
  return Buffer.concat([head, ...parts.flatMap(p => [p, Buffer.alloc(-p.length & 3)]), Buffer.alloc(40), section(1, 1, 6, 1), section(7, 2, 0, 2, 3, syms.length, 16), section(15, 3, 0, 3), section(23, 3, 0, 4)])
}

/** What it prints for a file: { address, bytes, text }, with data: true where it takes the bytes for data (for AVR those lines have no tab). Not in the text: white space, names in <>, and what stands behind an @ (Thumb) or # (RISC-V). Unknown codes have the text ''. */
export function* dump(kind, data) {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'disasm-')), file = path.join(dir, 'x.elf'), text = path.join(dir, 'x.txt')
  try {
    fs.writeFileSync(file, data); const out = fs.openSync(text, 'w')
    try { execFileSync(TOOL, ['-d', '-z', ...KINDS[kind].args, file], { stdio: ['ignore', out, 'inherit'] }) } finally { fs.closeSync(out) }
    const all = fs.readFileSync(text, 'latin1')
    for (let i = 0, j; i < all.length; i = j + 1) {
      j = all.indexOf('\n', i); if (j < 0) j = all.length
      const m = /^ *([0-9a-f]+): ((?:[0-9a-f]{2} |[0-9a-f]{4,8} )+)\s*(.*)$/.exec(all.slice(i, j)); if (!m) continue
      yield { address: parseInt(m[1], 16), bytes: m[2].replace(/ /g, '').length / 2, text: plain(m[3]), ...(/^\.(word|short|byte)\b/.test(m[3]) || kind === 'avr' && !/\t/.test(all.slice(i, j)) ? { data: true } : {}) }
    }
  } finally { fs.rmSync(dir, { recursive: true, force: true }) }
}
export const plain = s => s.replace(/\s+[@#] .*$/, '').replace(/<unknown>/, '').replace(/\s*<[^>]*>/g, '').replace(/\s+/g, ' ').trim()
