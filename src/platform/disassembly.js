// SPDX-License-Identifier: AGPL-3.0-or-later
// The instructions of a linked program, and where they belong in the project. The Ada module "costs" decodes them, puts
// them under their lines and writes the text for copying, in a worker; this turns lines into places of the project. The compiler saw the text at 79 columns and the editor lays it out anew, so a place is a token.
import { aside } from '../core/aside.js'
import { lex } from '../ada/syntax.js'
import { keys } from './costs.js'

export const hex = n => n.toString(16).padStart(8, '0')

export class Image {
  /** r: result of build() in src/compiler/driver.js, prog: what it compiled */
  constructor(r, prog) { this.r = r; this.prog = prog; this.lists = new Map(); this.asked = new Map(); this.texts = new Map() }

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

  /** The listing of a subprogram if it was asked for before and has come, else undefined */
  have(s) { return this.lists.get(s.address) }
  /**
   * s: an element of "all" from measure(). -> { rows, groups }, rows as ada/costs/costs.ads describes them.
   * groups: [{ first, last, data, chain, through }] as there, but chain: [{ file, line, who, home, first }], with the names of files.
   */
  async listing(s) {
    if (!this.have(s)) {
      if (!this.asked.has(s.address)) this.asked.set(s.address, this.ask('disassemble', s).finally(() => this.asked.delete(s.address)))
      const { rows, groups, places, files } = await this.asked.get(s.address), at = places.map(p => ({ ...p, file: files[p.file], home: files[p.home] }))
      if (!this.have(s)) { for (const r of rows) if (r.file !== undefined) r.file = files[r.file]; for (const g of groups) g.chain = g.chain.map(i => at[i]); this.lists.set(s.address, { rows, groups }) }
    }
    return this.have(s)
  }
  async ask(call, s, more) { return (await aside('costs').exchange(call, { first: s.address, last: s.address + Math.max(1, s.size) - 1, title: s.title, specs: this.r.registers, ...more }, this.r.elf)).value }
  /** The listing as text, one instruction on a line */
  async text(s, board) {
    const names = new Set((await this.listing(s)).groups.map(g => g.chain[0]?.file)), sources = [...names].map(name => ({ name, text: name && this.r.source(name) })).filter(x => x.text)
    return this.ask('text', s, { size: s.size, board, sources })
  }
  /** The text of a place without its indentation, '' if there is none */
  line(p) { return this.file(p.file)?.lines[p.line - 1]?.trim() || '' }
}
export const short = file => file.replace(/^.*\//, '')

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
