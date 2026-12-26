// SPDX-License-Identifier: AGPL-3.0-or-later
// The instructions of a linked program, and where they belong in the project. The Ada module "costs" decodes them and knows their lines; this
// turns lines into places of the project. The compiler saw the text at 79 columns and the editor lays it out anew, so a place is a token.
import { load } from '../core/ada.js'
import { lex } from '../ada/syntax.js'
import { keys } from './costs.js'

export const hex = n => n.toString(16).padStart(8, '0')

export class Image {
  /** r: result of build() in src/compiler/driver.js, prog: what it compiled */
  static async open(r, prog) { return new Image(await load('costs'), r, prog) }
  constructor(module, r, prog) { this.module = module; this.r = r; this.prog = prog; this.lists = new Map(); this.texts = new Map() }

  /** A file the compiler read, by the name it has in the program: { lines, starts, toks }, or null */
  file(name) {
    if (!this.texts.has(name)) {
      const text = this.r.source(name); let at = 0
      this.texts.set(name, text === null ? null : { lines: text.split('\n'), starts: text.split('\n').map(l => { const a = at; at += l.length + 1; return a }), toks: lex(text).toks })
    }
    return this.texts.get(name)
  }
  /** The document of the project a file was made from, or null */
  doc(name) { return name?.startsWith('/app/') ? this.prog.docs[name.slice(5)] ?? null : null }
  /** The first token of a line, or -1 */
  token(name, line) { const f = this.file(name), from = f?.starts[line - 1], to = f?.starts[line] ?? Infinity; return from === undefined ? -1 : f.toks.findIndex(t => t.from >= from && t.from < to) }
  /** The lines these tokens of a document are on: Set of "file:line" */
  lines(doc, tokens) {
    const name = Object.keys(this.prog.docs).find(f => this.prog.docs[f] === doc), f = name && this.file('/app/' + name), out = new Set(); if (!f) return out
    for (const k of tokens) if (f.toks[k]) out.add(`/app/${name}:${f.starts.findLastIndex(x => x <= f.toks[k].from) + 1}`)
    return out
  }
  /** Whether a document still has the words it was compiled from: only then its tokens are those of the program. */
  same(doc, text) {
    const name = Object.keys(this.prog.docs).find(f => this.prog.docs[f] === doc), f = name && this.file('/app/' + name); if (!f || text === undefined) return false
    if (f.seen !== text) { const T = lex(text).toks; f.seen = text; f.same = T.length === f.toks.length && T.every((t, i) => t.s === f.toks[i].s) }
    return f.same
  }

  /**
   * s: an element of "all" from measure(). -> { rows, groups }, rows as ada/costs/costs.ads describes them.
   * groups: [{ first, last, chain }] of rows from the same line; chain: [{ file, line, who }] from the line itself outwards along the calls of inlined subprograms.
   */
  listing(s) {
    if (this.lists.has(s.address)) return this.lists.get(s.address)
    const { rows, places, files } = this.module.exchange('disassemble', { first: s.address, last: s.address + Math.max(1, s.size) - 1, specs: this.r.registers }, this.r.elf).value, groups = []
    const chain = i => { const out = []; for (; i !== undefined; i = places[i].from) out.push({ file: files[places[i].file], line: places[i].line, who: places[i].who }); return out }
    rows.forEach((r, i) => { const g = groups.at(-1); if (g && g.place === r.place && g.data === !!r.data) g.last = i; else groups.push({ first: i, last: i, place: r.place, data: !!r.data, chain: chain(r.place) }); if (r.file !== undefined) r.file = files[r.file] })
    const list = { rows, groups }; this.lists.set(s.address, list); return list
  }

  /** The listing as text, one instruction on a line */
  text(s, board) {
    const { rows, groups } = this.listing(s), out = [`${s.title} on ${board}: ${s.instructions} instructions, ${s.size} bytes from 0x${hex(s.address)}`], wide = rows.reduce((n, r) => Math.max(n, r.bytes.length), 0)
    for (const g of groups) {
      const p = g.chain[0]; out.push('', g.data ? '; data' : !p ? '; no source line' : `; ${p.line ? `${short(p.file)}:${p.line}  ${this.line(p)}` : 'no single source line'}${through(s, g.chain) ? `  (inlined: ${through(s, g.chain)})` : ''}`)
      for (const r of rows.slice(g.first, g.last + 1)) out.push(`${hex(r.at)}  ${r.bytes.padEnd(wide)}  ${r.name.padEnd(7)} ${r.operands}`.trimEnd().padEnd(r.note ? wide + 45 : 0) + (r.note ? `  ; ${r.note}` : ''))
    }
    return out.join('\n') + '\n'
  }
  /** The text of a place without its indentation, '' if there is none */
  line(p) { return this.file(p.file)?.lines[p.line - 1]?.trim() || '' }
}
export const short = file => file.replace(/^.*\//, '')
/** The way from the shown subprogram s to an inlined one: "Main › Climate.Measure", or '' */
export const through = (s, chain) => chain.some(p => p.who) ? [s.title, ...chain.map(p => p.who).filter(Boolean).reverse()].join(' › ') : ''

/** The declaration with this key, or undefined */
export const declaration = (w, key) => [...keys(w)].find(([, k]) => k === key)?.[0]
/** The innermost subprogram or task around a position of the text: { sym, key } or null */
export function around(w, doc, pos) {
  const u = w?.units.find(x => x.doc === doc); if (!u) return null
  const T = u.tree.toks, all = keys(w); let best = null
  for (const s of u.symbols) {
    if (!/^(subprogram|task)$/.test(s.kind) || !s.item || !T[s.item.a] || T[s.item.a].from > pos || pos > T[s.item.b - 1].to || (best && best.item.a > s.item.a)) continue
    if (all.has(w.canonical(s))) best = s
  }
  return best && { sym: w.canonical(best), key: all.get(w.canonical(best)) }
}
