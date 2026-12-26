// SPDX-License-Identifier: AGPL-3.0-or-later
// Compares the decoder (ada/costs/decoder.ads) with llvm-objdump 18.1: every 16-bit code of each processor, a choice of 32-bit codes
// (codes.mjs), and every instruction of the images that images.mjs builds.
//   node test/disasm/check.mjs [codes | samples | all] [seed]     codes: without images; samples: only those of the IDE's sample projects; all is the default
//   node test/disasm/check.mjs write      -> expected.json for test/disasm.test.mjs, from llvm-objdump alone
// LLVM_OBJDUMP names another llvm-objdump. The options are in objdump.mjs. test/disasm.test.mjs compares with the committed expected.json instead.
//
// What differs, and is left out here:
//   - names in <> and what llvm-objdump writes behind @ (Thumb: addresses of constants, distances of jumps): the view says this in its own way
//   - data between code: .word, .short and .byte with their divisions, and AVR's tables, which llvm-objdump shows as bytes; compared is that both take it for data
//   - AVR: a code that is no instruction takes four bytes in llvm-objdump, two here, because AVR instructions may follow at any even address
//   - code at odd addresses, which no processor can run: the ELF file with the Uno's whole library has a few sections there, because it is linked without the script for the board
import fs from 'node:fs'
import { load } from '../../src/core/ada.js'
import { dump, elf as file, kindOf, KINDS, version } from './objdump.mjs'
import { all16, codes32, lists, sums, texts } from './codes.mjs'

const m = await load('costs'), decoder = new TextDecoder()
/** What the decoder says about code at an address: Map of address -> { text, bytes }. */
export function decode(kind, code, address) {
  const out = new Map(), part = 0x40000
  for (let at = 0; at < code.length; at += part) { let a = address + at; for (const l of decoder.decode(m.exchange('decode', { processor: kind, address: a }, code.subarray(at, at + part)).data).split('\n')) if (l) { out.set(a, { bytes: +l[0], text: l.slice(2).trim() }); a += +l[0] } }
  return out
}
/** ours: what decode() returned, theirs: what dump() yields. -> { n: instructions compared, unknown: codes both do not know, data: lines with data, odd: lines at odd addresses, bad: [text] } */
export function compare(kind, ours, theirs) {
  let n = 0, unknown = 0, data = 0, odd = 0; const bad = [], note = s => bad.push(s)
  for (const t of theirs) {
    const o = ours.get(t.address), at = '0x' + t.address.toString(16)
    if (t.address & 1) odd++
    else if (t.data) { data++; for (let i = 0; i < t.bytes; i += 2) if (ours.get(t.address + i)?.text) note(`${at}: "${ours.get(t.address + i).text}", data in llvm-objdump`) }
    else if (!o) note(`${at}: llvm-objdump has "${t.text}", nothing starts there here`)
    else if (o.text !== t.text) note(`${at}: "${o.text}", llvm-objdump has "${t.text}"`)
    else if (o.bytes !== t.bytes && !(kind === 'avr' && !t.text)) note(`${at}: ${o.text} has ${o.bytes} bytes, in llvm-objdump ${t.bytes}`)
    if (!t.data && !(t.address & 1)) t.text ? n++ : unknown++
  }
  return { n, unknown, data, odd, bad }
}

/** The sections of an ELF file that hold code, as [first, last] address. */
function code(elf) {
  const d = new DataView(elf.buffer, elf.byteOffset), u = o => d.getUint32(o, true), l = []
  for (let i = 0; i < d.getUint16(48, true); i++) { const s = u(32) + 40 * i; if (u(s + 4) === 1 && u(s + 8) & 4 && u(s + 20)) l.push([u(s + 12), u(s + 12) + u(s + 20) - 1]) }
  return l
}

/** What llvm-objdump says about the lists of the unit test: sums of all texts, and for reading one example of each instruction as [address, bytes, text]. */
function write() {
  const all = { tool: `llvm-objdump ${version()}` }
  for (const [kind, k] of Object.entries(KINDS)) {
    const o = all[kind] = { options: ['-d', '-z', ...k.args].join(' ') }, names = new Map()
    for (const [name, code] of Object.entries(lists(kind))) {
      const at = new Map(); for (const x of dump(kind, file(kind, code, k.mark ? [{ name: k.mark, at: 0 }] : []))) { at.set(x.address, x.text); const n = x.text.split(' ')[0]; if (n && !(x.address - k.base & 3)) (names.get(n) || names.set(n, []).get(n)).push([x.address, code.subarray(x.address - k.base, x.address - k.base + x.bytes).toString('hex'), x.text]) }
      o[name] = sums(texts(code, k.base, a => at.get(a)))
    }
    o.examples = [...names.keys()].sort().map(n => { const l = names.get(n); return l[l.length >> 1] })
  }
  const list = l => '[\n' + l.map(x => '      ' + JSON.stringify(x)).join(',\n') + ']'
  fs.writeFileSync(new URL('expected.json', import.meta.url), `{\n  "tool": ${JSON.stringify(all.tool)},\n${Object.keys(KINDS).map(k => `  "${k}": {\n    "options": ${JSON.stringify(all[k].options)},\n    "short": ${JSON.stringify(all[k].short)},\n    "long": ${JSON.stringify(all[k].long)},\n    "examples": ${list(all[k].examples)}\n  }`).join(',\n')}\n}\n`)
}

if (process.argv[1]?.endsWith('check.mjs') && process.argv[2] === 'write') write()
else if (process.argv[1]?.endsWith('check.mjs')) {
  const what = process.argv[2] || 'all', seed = +process.argv[3] || 1, l = [], num = n => n.toLocaleString('en'); let failed = 0
  if (!['codes', 'samples', 'all'].includes(what)) { console.error('usage: node test/disasm/check.mjs [codes | samples | all] [seed], or write'); process.exit(2) }
  console.log(`llvm-objdump ${version()}, seed ${seed}`)
  const say = (name, r) => { failed += r.bad.length; console.log(`${name}: ${num(r.n)} instructions the same, ${num(r.unknown)} codes that are none${r.data ? `, ${num(r.data)} lines of data` : ''}${r.odd ? `, ${r.odd} lines at odd addresses left out` : ''}${r.bad.length ? `, ${num(r.bad.length)} DIFFERENCES\n  ` + r.bad.slice(0, 20).join('\n  ') : ''}`) }
  for (const [kind, k] of Object.entries(KINDS)) for (const [name, code] of [['every 16-bit code', all16(kind)], ['32-bit codes', codes32(kind, 200000, seed)]])
    say(`${kind}, ${name}`, compare(kind, decode(kind, code, k.base), dump(kind, file(kind, code, k.mark ? [{ name: k.mark, at: 0 }] : []))))
  if (what !== 'codes') {
    const { images } = await import('./images.mjs')
    await images((name, board, elf) => {
      const kind = kindOf(board), ours = new Map()
      for (const [first, last] of code(elf)) for (const x of m.exchange('disassemble', { first, last }, elf).value.rows) if (!x.data) ours.set(x.at, { bytes: (x.bytes.length + 1) / 3, text: `${x.name} ${x.operands}`.trim() }); else if (x.name === '.short') ours.set(x.at, { bytes: 2, text: '' })
      say(name, compare(kind, ours, dump(kind, elf)))
    }, { samples: what === 'samples' })
  }
  if (failed) { console.log(`${num(failed)} differences`); process.exit(1) }
}
