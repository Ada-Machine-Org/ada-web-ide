// SPDX-License-Identifier: AGPL-3.0-or-later
// Symbol model: declarations, scopes and name resolution over parsed units.
//
// A World is the set of units one target sees: the portable packages, that
// target's variant of Board, and the crates' specs. Resolution runs once per
// selected target, so "undefined on the Uno only" is a normal answer.
// Declarations and names are worked out in Ada (ada/language/model.ads and worlds.ads); this turns the answers into objects.
import { language, ask, read } from './syntax.js'

const [STANDARD, PREDEFINED] = language.call('names').map(l => new Set(l.split(' ')))

export class Sym {
  constructor(o) { Object.assign(this, o) }
  get lower() { return this.name.toLowerCase() }
}
class Scope {
  constructor(owner, parent, a, b) { this.owner = owner; this.parent = parent; this.a = a; this.b = b; this.decls = new Map(); this.uses = []; this.all = [] }
  add(s) { const l = this.decls.get(s.lower); l ? l.push(s) : this.decls.set(s.lower, [s]); this.all.push(s); s.scope = this }
}

const SYMBOL = ['package', 'subprogram', 'task', 'protected', 'type', 'literal', 'object', 'param', 'component', 'exception', 'label']
const FLAGS = ['private', 'generic', 'instance', 'function', 'entry', 'complete', 'abstract', 'subtype', 'constant', 'loop', 'handler', 'callback', 'formal']

/** Declaration pass over one compilation unit. Independent of every other unit. */
export function declare(src, meta) {
  const { tree, all: items, ints: d, p: start } = read('declare', src), T = tree.toks; let p = start
  const unit = { ...meta, src, tree, scopes: [], scopeAt: new Array(T.length), declAt: new Map(), withs: [], symbols: [], endNames: [], name: null, root: null, main: null }
  const pair = () => [d[p++], d[p++]], join = r => T.slice(...r).map(t => t.s).join(''), list = f => { for (let n = d[p++]; n > 0; n--) f(d[p++], pair()) }
  const scopes = unit.scopes, symbols = unit.symbols, links = []
  for (let n = d[p++]; n > 0; n--) {
    const s = new Scope(null, null, 0, 0); links.push([s, d[p++], d[p++]]); s.a = d[p++]; s.b = d[p++]
    const it = items[d[p++]]; if (it) it.formals = s
    if (d[p++]) s.around = unit
    scopes.push(s)
  }
  const withParams = []
  for (let n = d[p++]; n > 0; n--) {
    const kind = SYMBOL[d[p++]], f = d[p++], on = i => f >> i & 1, tok = d[p++], t = T[tok], s = new Sym({ kind, name: t.s, unit, tok, from: t.from, to: t.to })
    FLAGS.forEach((x, i) => { if (on(i)) s[x] = true })
    if (f >> 21) s.part = f >> 21 === 1 ? 'spec' : 'body'
    const scope = scopes[d[p++]], item = items[d[p++]], target = d[p++], of = symbols[d[p++]], index = d[p++], ofType = symbols[d[p++]], inside = scopes[d[p++]], formals = scopes[d[p++]]
    if (item) s.item = item
    if (target >= 0) s.target = target
    if (of) s.of = of
    if (index >= 0) s.index = index
    if (ofType) s.ofType = ofType
    if (inside) s.body = inside
    if (on(18)) s.members = inside
    if (formals) s.formals = formals.all.slice()
    if (on(13)) { s.mode = T.slice(...pair()).map(x => x.v).filter(x => x === 'in' || x === 'out').join(' ') || 'in'; s.type = s.init = null }
    if (on(14)) withParams.push([s, ...pair()])
    if (on(15)) s.type = pair()
    if (on(16)) s.init = pair()
    if (on(17)) s.def = pair()
    if (on(19)) s.full = item.name ? join(item.name) : s.name
    if (on(20)) s.profileEnd = d[p++]
    symbols.push(s); unit.declAt.set(tok, s); if (scope) scope.add(s)
  }
  for (const [s, a, n] of withParams) s.params = symbols.slice(a, a + n)
  for (const [s, owner, parent] of links) { s.owner = symbols[owner] || null; s.parent = scopes[parent] || null }
  unit.context = scopes[0]
  list((scope, r) => scopes[scope].uses.push(r))
  list((item, [a, b]) => unit.withs.push({ name: join([a, b]), a, b, item: items[item] }))
  list((sym, [a]) => unit.endNames.push([a, symbols[sym]]))
  const main = symbols[d[p++]], item = items[d[p++]], root = scopes[d[p++]]
  if (main) { unit.main = main; unit.root = root; unit.name = main.full || main.name; unit.item = item }
  for (let k = 0; p < d.length;) { const s = scopes[d[p++]], end = d[p++]; while (k < end) unit.scopeAt[k++] = s }
  return unit
}

// The module keeps the texts and worlds it was given until nothing here refers to them any more.
const slots = new WeakMap(), dropUnit = new FinalizationRegistry(slot => language.call('drop', [[slot], []])), dropWorld = new FinalizationRegistry(id => language.call('drop', [[], [id]]))
function slotOf(unit) {
  let n = slots.get(unit)
  if (!n) { n = ask('unit', unit.src, [unit.part === 'body', !!unit.origin]).value; slots.set(unit, n); dropUnit.register(unit, n) }
  return n
}
const OPAQUE = { '-2': { opaque: true }, '-3': { opaque: true, standard: true }, '-4': { opaque: true, guessed: true } }
const CODES = ['no-unit', 'no-param', 'missing-with', 'undefined', 'no-member', 'range']

export class World {
  /** @param units units visible to one target; @param target { id, name } */
  constructor(units, target) {
    this.target = target; this.units = units; this.unsure = new Set(); this.canon = new Map(); this.completion = new Map()
    this.bySlot = new Map(units.map(u => [slotOf(u), u]))
    const { value, ints } = ask('world', '', [...this.bySlot.keys()]), r = this.reader(ints), named = () => new Map(r.list(() => { const u = this.bySlot.get(r.int()); return [u.name.toLowerCase(), u] }))
    this.id = value; dropWorld.register(this, value)
    this.specs = named(); this.bodies = named()
    while (r.more()) { const d = r.sym(), c = r.sym(); this.canon.set(c, d); if (r.int()) this.completion.set(d, c) }
  }
  canonical(s) { return this.canon.get(s) || s }

  reader(d) {
    let p = 0
    const int = () => d[p++], list = f => Array.from({ length: d[p++] }, f)
    return { int, list, real: () => { p += 2; return new Float64Array(d.slice(p - 2, p).buffer)[0] }, more: () => p < d.length, sym: () => { const u = d[p++], s = d[p++]; return u ? this.bySlot.get(u).symbols[s] : OPAQUE[s] || null } }
  }
  ask(name, unit, ...args) {
    const { value, ints } = ask(name, '', [this.id, unit ? slotOf(unit) : 0, ...args]), r = this.reader(ints)
    return { value, r, done: x => { r.list(() => this.unsure.add(this.bySlot.get(r.int()).tree.toks[r.int()])); return x } }
  }
  about(name, s, f) { const { r, done } = this.ask(name, s.unit, s.unit.symbols.indexOf(s)); return done(f(r)) }

  /** What a simple name can mean in a scope of the unit; null if it is not declared. */
  lookup(name, scope, unit) { const { r, done } = this.ask('lookup', unit, unit.scopes.indexOf(scope), name.toLowerCase()), l = r.list(r.sym); return done(l.length ? l : null) }
  /** Names in the with clauses that count for a unit. */
  withed(unit) { const { value, done } = this.ask('withed', unit); return done(new Set(value)) }
  /** What a renaming, instance or formal package stands for. */
  follow(s) { return !s || s.opaque ? s : this.about('follow', s, r => r.sym()) }
  typeOf(s) { return !s || s.opaque ? null : this.about('type', s, r => r.sym()) }
  /** What the dotted name starting at token k means: { parts: [{ tok, syms, sym, from }], last, end, skipped }. */
  nameAt(unit, k, scope = null, plain = false) {
    const { r, done } = this.ask('name', unit, k, scope ? unit.scopes.indexOf(scope) : -1, plain), last = r.sym(), end = r.int()
    const parts = r.list(() => { const tok = r.int(), l = r.list(r.sym), sym = r.sym(), from = r.sym(); return { tok, syms: l.length ? l : null, sym, from } })
    return done({ parts, last, end, skipped: r.list(() => [r.int(), r.int(), r.sym()]) })
  }
  /** Names usable at token k, innermost first. */
  visible(unit, k) { const { r, done } = this.ask('visible', unit, k); return done(r.list(r.sym)) }
  membersOf(s) { return !s || s.opaque ? [] : this.about('members', s, r => r.list(r.sym)) }
  /** All identifier occurrences of a unit: token -> symbol, plus problems. */
  resolve(unit) {
    const { value, r, done } = this.ask('resolve', unit, [...this.opaqueUnits || []]), T = unit.tree.toks
    const refs = new Map(r.list(() => [r.int(), r.sym()])), known = new Set(); for (let k; (k = r.int()) >= 0;) known.add(k)
    const problems = value.map(([from, tok, code, msg, name]) => {
      const p = { from: T[from].from, to: T[tok].to, msg, tok, code: CODES[code] }, owner = r.sym(), near = r.list(r.sym)
      if (code === 0 || code === 2) p.name = name
      if (owner) p.owner = owner
      if (p.code === 'range') p.msg += ` (${r.real()} .. ${r.real()})`
      if (/^(no-param|undefined|no-member)$/.test(p.code)) p.near = near.map(s => s.name)
      return p
    })
    return done({ refs, problems, known })
  }
}

/** The arguments between the parenthesis at token `open` and its counterpart: tokens a..b each, and the name before =>. */
export function argsAt(T, open) {
  let e = open, d = 0; for (; e < T.length - 1; e++) { if (T[e].v === '(') d++; else if (T[e].v === ')' && --d === 0) break }
  const out = []; let s = open + 1; d = 0
  for (let k = open + 1; k <= e; k++) {
    if (T[k].v === '(') d++; else if (T[k].v === ')' && k < e) d--
    else if ((T[k].v === ',' && !d) || k === e) { if (k > s) out.push({ a: s, b: k, name: T[s].k === 'id' && T[s + 1]?.v === '=>' ? T[s].v : null }); s = k + 1 }
  }
  return out
}

export const num = s => { const t = s.replace(/_/g, ''), m = /^(\d+)#([\da-fA-F]+)#$/.exec(t); return m ? parseInt(m[2], +m[1]) : /^\d+$/.test(t) ? +t : NaN }

/** One-line declaration text, as shown in hovers, completion and the symbol list. */
export function signature(s) {
  const T = s.unit.tree.toks, txt = (a, b) => { let o = ''; for (let k = a; k < b; k++) { const x = T[k - 1]?.v, y = T[k].v; o += (k > a && !/^[.'(]$/.test(x) && !/^[.',;)]$/.test(y) && !(y === '**' || x === '**') ? ' ' : '') + T[k].s } return o }
  switch (s.kind) {
    case 'subprogram': {
      if (s.instance) return `${s.function ? 'function' : 'procedure'} ${s.name} is ${txt(s.target - 1, s.item.b - 1)}`
      const ps = s.params?.length ? ' (' + s.params.map(p => `${p.name} : ${p.mode === 'in' ? '' : p.mode + ' '}${p.type ? txt(...p.type) : ''}${p.init ? ' := ' + txt(...p.init) : ''}`).join('; ') + ')' : ''
      return `${s.entry ? 'entry' : s.function ? 'function' : 'procedure'} ${s.name}${ps}${s.type ? ' return ' + txt(...s.type) : ''}`
    }
    case 'package': return `${s.generic ? 'generic ' : ''}package ${s.full || s.name}${s.instance ? ' is new ' + txt(s.target, nameEnd(T, s.target)) : ''}`
    case 'type': return `${s.subtype ? 'subtype' : 'type'} ${s.name}${s.def ? ' is ' + (s.item?.record ? 'record …' : clip(txt(...s.def))) : ''}`
    case 'literal': return `${s.name} : ${s.ofType.name}`
    case 'object': case 'param': case 'component':
      return `${s.name} : ${s.constant && s.kind === 'object' && !s.loop ? 'constant ' : ''}${s.kind === 'param' && s.mode !== 'in' ? s.mode + ' ' : ''}${s.type ? clip(txt(...s.type)) : s.loop ? 'loop parameter' : ''}${s.init ? ' := ' + clip(txt(...s.init)) : ''}`
    default: return `${s.kind} ${s.name}`
  }
}
/**
 * The whole declaration, laid out for `width` columns like in an editor of that width; see ada/language/excerpts.ads.
 * tokens: for each token of the text the one of the symbol's unit it stands for, or -1.
 */
export function declaration(s, width) { const { value, ints } = ask('declaration', s.unit.src, [s.unit.symbols.indexOf(s), Math.floor(width)]); return { text: value, tokens: [...ints] } }
/** Where a position is, in symbols: "Climate.Measure". Positions in lines change with every reflow. */
export function whereIs(u, pos) {
  if (!u?.name) return u?.doc || ''
  let best = null
  for (const s of u.symbols) if (s.body && s !== u.main && s.item && /subprogram|package|protected|task/.test(s.kind)) { const T = u.tree.toks; if (T[s.item.a].from <= pos && pos <= T[s.item.b - 1].to && (!best || s.item.a > best.item.a)) best = s }
  const path = []; for (let s = best; s && s !== u.main; s = s.scope?.owner) path.unshift(s.name)
  return [u.name, ...path].join('.')
}
const nameEnd = (T, k) => { k++; while (T[k]?.v === '.') k += 2; return k }
const clip = s => s.length > 60 ? s.slice(0, 57) + '…' : s

/** Leading comment of a declaration, joined to prose. */
export function docOf(s) {
  const T = s.unit.tree.toks, it = s.item; if (!it) return ''
  const own = (T[it.a0 ?? it.a]?.lead || []), trail = T[it.b - 1]?.trail || []
  let lead = own; for (let i = own.length - 1; i > 0; i--) if (own[i].blank) { lead = own.slice(i); break }
  if (s.unit.main === s && !lead.length) lead = T[0]?.lead || []
  const t = [...lead, ...trail].map(c => c.text.replace(/^--+\s*/, '').replace(/-{4,}/g, '').trim()).filter(Boolean).join(' ')
  return t
}
export { PREDEFINED, STANDARD }
