// SPDX-License-Identifier: AGPL-3.0-or-later
// Symbol model: declarations, scopes and name resolution over parsed units.
//
// A World is the set of units one target sees: the portable packages, that
// target's variant of Board, and the crates' specs. Resolution runs once per
// selected target, so "undefined on the Uno only" is a normal answer.
// All of it is worked out in Ada (ada/language/model.ads, worlds.ads and projects.ads); this turns the answers into objects.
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

/** Declaration pass over one compilation unit. Independent of every other unit. The module only keeps the text if `keep` says so, else once a world needs it. */
export function declare(src, meta, keep = false) {
  const { tree, all: items, ints: d, p: start, slot } = keep ? read('text', src, about(meta)) : read('declare', src), T = tree.toks; let p = start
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
  if (slot) hold(unit, slot)
  return unit
}

// The module keeps the texts and worlds it was given until nothing here refers to them any more.
const drops = [0, 1, 2].map(i => new FinalizationRegistry(id => language.call('drop', [0, 1, 2].map(k => k === i ? [id] : [])))), slots = new WeakMap()
const about = meta => [meta.part === 'body', !!meta.origin], hold = (unit, slot) => { slots.set(unit, slot); drops[0].register(unit, slot) }
/** The number under which the module has a text. */
export function slotOf(unit) { if (!slots.has(unit)) hold(unit, ask('unit', unit.src, about(unit)).value); return slots.get(unit) }
/** A declaration as the module names it. */
export const refOf = s => [slotOf(s.unit), s.unit.symbols.indexOf(s)]
const OPAQUE = { '-2': { opaque: true }, '-3': { opaque: true, standard: true }, '-4': { opaque: true, guessed: true } }
const CODES = ['no-unit', 'no-param', 'missing-with', 'undefined', 'no-member', 'range']

/** Replaces a getter by its value. */
const lasting = (o, name, value) => { Object.defineProperty(o, name, { value, enumerable: true }); return value }

export class World {
  /** @param units units visible to one target; @param target { id, name }; @param id if the module has this world already */
  constructor(units, target, id = 0) {
    this.target = target; this.units = units; this.unsure = new Set()
    const made = id ? null : ask('world', '', units.map(slotOf)); this.id = id || made.value; this.pairs = made?.ints; drops[1].register(this, this.id)
  }
  get bySlot() { return lasting(this, 'bySlot', new Map(this.units.map(u => [slotOf(u), u]))) }
  /** Specs and bodies by name, and what belongs together: canon from a completion to its declaration, completion the other way. */
  get specs() { return this.linked().specs }
  get bodies() { return this.linked().bodies }
  get canon() { return this.linked().canon }
  get completion() { return this.linked().completion }
  linked() {
    if (this.links) return this.links
    const r = this.reader(this.pairs || ask('pairs', '', [this.id]).ints), named = () => new Map(r.list(() => { const u = this.bySlot.get(r.int()); return [u.name.toLowerCase(), u] }))
    const l = this.links = { specs: named(), bodies: named(), canon: new Map(), completion: new Map() }; this.pairs = null
    while (r.more()) { const d = r.sym(), c = r.sym(); l.canon.set(c, d); if (r.int()) l.completion.set(d, c) }
    return l
  }
  canonical(s) { return this.canon.get(s) || s }

  reader(d) {
    let p = 0
    const int = () => d[p++], list = f => Array.from({ length: d[p++] }, f)
    return { int, list, real: () => { p += 2; return new Float64Array(d.slice(p - 2, p).buffer)[0] }, more: () => p < d.length, sym: () => { const u = d[p++], s = d[p++]; return u ? this.bySlot.get(u).symbols[s] : OPAQUE[s] || null } }
  }
  ask(name, unit, ...args) { return this.send(name, '', unit, ...args) }
  /** The same with a text. */
  send(name, text, unit, ...args) {
    const { value, ints } = ask(name, text, [this.id, unit ? slotOf(unit) : 0, ...args]), r = this.reader(ints)
    return { value, r, done: x => { r.list(() => this.unsure.add(this.bySlot.get(r.int()).tree.toks[r.int()])); return x } }
  }
  about(name, s, f) { const { r, done } = this.ask(name, s.unit, s.unit.symbols.indexOf(s)); return done(f(r)) }

  /** The project's own units: [slot, unit] */
  ownUnits() { return [...this.bySlot].filter(([, u]) => u.doc) }
  /** The subprograms and tasks these declare: [[symbol, key, name]]; see ada/language/subprogram_keys.ads. */
  keys() { const { value, r } = this.ask('keys', null, this.ownUnits().map(([n]) => n)); return value.map(([key, name]) => [r.sym(), key, name]) }
  /** Where they are declared in the files that were compiled. fileOf(unit) -> { name, text } or null */
  declared(fileOf) {
    const own = this.ownUnits(), files = own.flatMap(([n, u]) => { const f = fileOf(u); return f ? [[n, f.name, f.text]] : [] })
    return this.send('declared', files.map(f => f[2]).join(''), null, own.map(([n]) => n), files.map(([n, name, text]) => [n, name, new TextEncoder().encode(text).length])).value
  }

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
    const { value, r, done } = this.ask('resolve', unit, this.opaqueUnits ? [...this.opaqueUnits] : this.own ? null : []), T = unit.tree.toks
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

/** What the names of one document of an analysis mean: refs, token -> symbol, and the tokens whose meaning is known. Asked for when somebody looks. */
class Names {
  constructor(world, args) { this.ask = () => { const r = world.reader(ask('refs', '', args()).ints), refs = new Map(r.list(() => [r.int(), r.sym()])), known = new Set(); while (r.more()) known.add(r.int()); lasting(this, 'refs', refs); lasting(this, 'known', known) } }
  get refs() { this.ask(); return this.refs }
  get known() { this.ask(); return this.known }
}
/** The world of one target in an analysis. seen: [[doc, its number in the analysis]] */
class SeenWorld extends World {
  constructor(units, target, id, analysis, index, seen) { super(units, target, id); this.own = true; this.refs = new Map(seen.map(([doc, i]) => [doc, new Names(this, () => [analysis.id, index, i])])) }
}
/** Refers to an analysis in the module. */
class Kept { constructor(id) { this.id = id; drops[2].register(this, id) } }
/**
 * The answer to "analyse" as objects: { units, worlds: Map(target -> World), problems: Map(doc -> [problem]), kept, stumbled }.
 * n of a problem: its number in the module, which the problems of others do not have. units: Map(doc -> unit); targets: those of the analysis; crates: the units of each crate of the library
 */
export function analysisOf(answer, units, targets, crates) {
  const kept = new Kept(answer.id), docs = [...units], worlds = new Map(answer.worlds.map(([id, its], i) => {
    const t = targets[i], seen = docs.flatMap(([doc, u], k) => !u.board || u.board === t.id ? [[doc, k]] : [])
    return [t.id, new SeenWorld([...seen.map(([doc]) => units.get(doc)), ...its.flatMap(c => crates[c])], t, id, kept, i, seen)]
  }))
  let all; const bySlot = n => (all ||= new Map([...units.values(), ...crates.flat()].map(u => [slotOf(u), u]))).get(n)
  const problems = new Map(answer.problems.map(([d, l]) => [docs[d][0], l.map((p, n) => { p.doc = docs[d][0]; p.n = n; for (const x of ['sym', 'owner']) if (p[x]) p[x] = bySlot(p[x][0]).symbols[p[x][1]]; return p })]))
  return { units, worlds, problems, kept, bySlot, stumbled: answer.stumbled.map(d => docs[d][0]) }
}

/** The value of an integer literal, else NaN. */
export const num = s => language.call('number', [s]) ?? NaN

const once = f => { const known = new WeakMap(); return s => { if (!known.has(s)) known.set(s, f(s)); return known.get(s) } }
/** One-line declaration text, as shown in hovers, completion and the symbol list. */
export const signature = s => signatures(s.unit).get(s)
const signatures = once(u => { const l = language.call('signatures', [slotOf(u)]); return new Map(u.symbols.map((s, i) => [s, l[i]])) })
/** The comments of a declaration, joined to prose. */
export const docOf = once(s => language.call('comment', refOf(s)))
/** Where a position is, in symbols: "Climate.Measure". Positions in lines change with every reflow. */
export const whereIs = (u, pos) => u?.name ? language.call('where', [slotOf(u), Math.max(0, pos)]) : u?.doc || ''
/**
 * The whole declaration, laid out for `width` columns like in an editor of that width; see ada/language/excerpts.ads.
 * tokens: for each token of the text the one of the symbol's unit it stands for, or -1.
 */
export function declaration(s, width) { const { value, ints } = ask('declaration', s.unit.src, [s.unit.symbols.indexOf(s), Math.floor(width)]); return { text: value, tokens: [...ints] } }
export { PREDEFINED, STANDARD }
