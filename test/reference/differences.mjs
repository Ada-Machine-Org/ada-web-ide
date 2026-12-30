// SPDX-License-Identifier: AGPL-3.0-or-later
// Where the Ada version is right and the JavaScript one is not. Everything that is not named here has to be the same.
// Symbols are compared by unit and token, since additional ones move the numbers of the others.
import { flat } from './flat.mjs'

/** Constructs whose names the JavaScript version did not declare, or put into another scope. The tokens of a text are joined by spaces. */
const DECLARES = [
  /<< \S+ >>/,                                         // labels
  /\baccept\b/,                                        // parameters of accept statements
  /\bwhen \S+ : /, /\bexception when\b/,               // handlers: the names of occurrences end with their own arm, blocks and loops in it declare names
  /\bentry \S+ \( [^;]*\) \(/, /\bentry \S+ \( for\b/, // entry families
  /\bfor\b[^;]*[[\]]/, /[[,] for\b/, /\( declare\b/,   // names in [for ...] and in declare expressions
  /(^|[;]|\bis|\bbegin|\bdeclare) \S+ renames\b/,      // X renames Y;
  /\bis separate\b/, /\bgeneric\b[^]*\buse\b/,
]
const text = u => u.tree.toks.map(t => t.v).join(' ')
const newer = u => DECLARES.some(r => r.test(text(u)))

/** The first difference between the declarations of a text, or null. */
export function declarations(old, now) {
  if (!newer(old)) { const a = JSON.stringify(flat(old)), b = JSON.stringify(flat(now)); let i = 0; while (a[i] === b[i] && i < a.length) i++; return a === b ? null : `declarations\n${a.slice(Math.max(0, i - 150), i + 150)}\n${b.slice(Math.max(0, i - 150), i + 150)}` }
  const of = s => JSON.stringify([s.kind, s.name, s.type, s.init, s.def, s.part, s.mode, s.target, !!s.constant, !!s.function, !!s.private, !!s.generic, s.params?.map(p => p.tok)])
  for (const [k, s] of old.declAt) { const x = now.declAt.get(k); if (!x || s.kind !== 'package' && s.kind !== 'subprogram' && of(s) !== of(x)) return `declaration of ${s.name} at token ${k}\n${of(s)}\n${x && of(x)}` }
  return null
}

export const id = l => { const m = new Map(l.map((u, i) => [u, i])); return s => s == null ? null : s.opaque ? `opaque${s.standard ? ' standard' : ''}${s.guessed ? ' guessed' : ''}` : `${m.get(s.unit)}:${s.tok}` }

/** Is `with` at token k of a text part of an expression: raise E with ..., (Parent with ...)? */
const inExpression = (T, k) => { let i = k - 1; while (T[i]?.k === 'id' || T[i]?.v === '.') i--; if (T[i]?.v === 'raise') return true; for (let d = 0; i >= 0; i--) { if (T[i].v === ')') d++; else if (T[i].v === '(' && d-- === 0) return true; else if (/^[;:]$/.test(T[i].v) && !d) return false } return false }
const behindWith = (T, k) => { for (; k >= 0 && T[k].v !== ';'; k--) if (T[k].v === 'with' && inExpression(T, k)) return true; return false }

/** Is token k in a use clause? A name there sees only the clauses ahead of that. */
const inUse = (T, k) => { for (; k >= 0 && T[k].v !== ';' && T[k].v !== 'is'; k--) if (T[k].v === 'use') return true; return false }

/**
 * The first difference that nothing explains between what a text means in two worlds of the units a and b, or null. f and g are resolve() of text i.
 * The Ada version may know more: a name it gives a meaning, or a problem it does not report, is no difference here; language.test.mjs has programs for these.
 */
export function resolutions(a, b, i, f, g) {
  const A = id(a), B = id(b), T = a[i].tree.toks, at = k => T.slice(Math.max(0, k - 6), k + 5).map(t => t.s).join(' ')
  const over = s => s && !s.opaque && s.kind === 'subprogram', fresh = s => s && !s.opaque && !a[b.indexOf(s.unit)].declAt.has(s.tok)
  const free = k => T[k].k !== 'id' || T[k + 1]?.v === 'at' /* a component in a layout */ || behindWith(T, k) || inUse(T, k) || T[k - 1]?.v === '.' && a[i].declAt.has(k)
  /** Is another overload called or indexed to the left of k, as in Both (1).X and Both (X => 1)? */
  const other = k => { let i = k - 1, d = T[i]?.v === '.' ? 0 : 1; if (!d) i--; for (; i > 0 && (d || T[i].v === ')'); i--) d += T[i].v === ')' ? 1 : T[i].v === '(' ? -1 : 0; const s = f.refs.get(i), t = g.refs.get(i); return chosen(s, t) && A(s) !== B(t) }
  const key = p => `${p.tok} ${p.code} ${p.msg.toLowerCase()}`  /* another overload may be written PUT */, was = new Set(f.problems.map(key))
  if (g.problems.some(p => !was.has(key(p)) && inUse(T, p.tok))) return null // then what that clause opened up is missing too
  for (const [k, s] of f.refs) {
    const t = g.refs.get(k); if (A(s) === B(t) || free(k) || fresh(t) || s.handler) continue // the names of occurrences ended too late
    if (shared(s, t)) continue
    if (over(s) && over(t) && s.lower === t.lower && s.unit.name === t.unit.name) continue // overloads whose bodies have no declaration of their own
    if (chosen(s, t) || (T[k - 1]?.v === '.' || T[k + 1]?.v === '=>') && other(k)) continue
    return `meaning of ${T[k].s} in ${at(k)}\n${A(s)}\n${B(t)}`
  }
  for (const p of g.problems) if (!was.has(key(p)) && !free(p.tok) && !f.refs.get(p.tok)?.handler) return `new problem ${p.msg} in ${at(p.tok)}`
  const found = k => T[k - 1]?.v === '.' && (g.refs.has(k - 2) && !f.refs.has(k - 2) || found(k - 2)) // the prefix was not known
  for (const k of f.known) if (!found(k) && !(T[k + 1]?.v === '=>' && other(k)) && !g.known.has(k) && !g.refs.has(k) && !free(k)) return `no longer known: ${T[k].s} in ${at(k)}`
  return null
}
/** Does a text of the project have a syntax error? What the others see of it then hangs on details of either version. */
export const broken = l => l.some(u => u.origin !== 'crate' && u.tree.errors.length)
/** A literal that several types have: the JavaScript version took the first one, the Ada version looks at the expected type (literals.test.mjs). */
export const shared = (s, t) => s && t && !s.opaque && !t.opaque && s.lower === t.lower && [s, t].some(x => x.kind === 'literal') && [s, t].every(x => x.kind === 'literal' || x.function)
/** Another overload, or a parameter of it: the JavaScript version looked only into the first scope and at the first words of an argument, the Ada version at all that is visible (overloads.test.mjs). A call does not mean a literal. */
export const chosen = (s, t) => {
  if (!s || !t || s.opaque || t.opaque || s.lower !== t.lower) return false
  if (s.kind === 'param' && t.kind === 'param') return !!s.of && !!t.of && s.of.lower === t.of.lower
  return t.kind === 'subprogram' && /^(subprogram|literal)$/.test(s.kind)
}
/** Is there a declaration with the name of a unit? The unit is meant even with a use clause for the package that holds the declaration. */
export function hidden(l) {
  const units = new Set(l.flatMap(u => u.withs.flatMap(w => w.name.toLowerCase().split('.')).concat(u.origin === 'crate' || !u.name ? [] : u.name.toLowerCase().split('.'))))
  return l.some(u => u.origin !== 'crate' && u.symbols.some(s => s !== u.main && units.has(s.lower)))
}
/** Have a subprogram and, say, a type or an object of one scope the same name? No compiler takes that, and either version means another one of them. */
export const clash = l => l.some(u => u.origin !== 'crate' && u.scopes.some(c => [...c.decls.values()].some(d => d.some(s => !/^(subprogram|literal|entry)$/.test(s.kind)) && d.some(s => s.kind === 'subprogram'))))
