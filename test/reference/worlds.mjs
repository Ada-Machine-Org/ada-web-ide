// SPDX-License-Identifier: AGPL-3.0-or-later
// The same units in a world of the JavaScript version and in one of the Ada version: is every answer the same?
// With exact, it has to be. Otherwise the Ada version may know more, as differences.mjs says.
import { id, resolutions, broken, hidden } from './differences.mjs'

/** { error, crashed, texts, unlike }: the first difference as text or null, how often the JavaScript version crashed, which nothing is compared with, and how many texts differ although one of them is broken or hides a unit. */
export function compareWorlds(Old, New, a, b, { next, queries = 0, resolve = 0, all = false, exact = false }) {
  const A = id(a), B = id(b), links = (m, f) => [...m].map(([k, s]) => [f(k), f(s)]), unit = (l, m) => [...m].map(([k, u]) => [k, l.indexOf(u)])
  let crashed = 0, texts = 0, unlike = 0, error = null; const loose = !exact && (broken(a) || hidden(a))
  const more = (x, y) => exact ? null : Array.isArray(x) && Array.isArray(y) && x.every(s => y.includes(s)) || x === null || /^opaque/.test(x) // the Ada version knows more
  const check = (what, f, g, better = null) => {
    if (error) return
    let x; try { x = f() } catch { crashed++; try { g() } catch (e) { error = `${what}: ${e.stack}` } return }
    let y; try { y = g() } catch (e) { error = `${what}: ${e.stack}`; return }
    const s = JSON.stringify(x), t = JSON.stringify(y); if (s === t) return
    if (better?.(x, y) || loose && better) return
    let i = 0; while (s[i] === t[i]) i++
    error = `${what}\nJavaScript …${s.slice(Math.max(0, i - 150), i + 150)}\nAda        …${t.slice(Math.max(0, i - 150), i + 150)}`
  }
  let v, w; check('world', () => { v = new Old.World(a, null) }, () => { w = new New.World(b, null) }); if (error || !v) return { error, crashed, texts, unlike }
  check('specs', () => [unit(a, v.specs), unit(a, v.bodies)], () => [unit(b, w.specs), unit(b, w.bodies)])
  check('completions', () => [links(v.completion, A), links(v.canon, A)].map(l => l.map(x => x.join())), () => [links(w.completion, B), links(w.canon, B)].map(l => l.map(x => x.join())), (x, y) => !exact && x.every((l, i) => more(l, y[i])))
  v.opaqueUnits = w.opaqueUnits = new Set(['pico_sdk', 'pico.sdk'])
  const name = (r, f) => [r.parts.map(p => [p.tok, p.syms?.map(f) ?? null, f(p.sym), f(p.from)]), f(r.last), r.end, r.skipped.map(([x, y, s]) => [x, y, f(s)])]
  const found = (r, f) => [links(r.refs, s => typeof s === 'number' ? s : f(s)), r.problems.map(p => ({ from: p.from, to: p.to, tok: p.tok, msg: p.msg, code: p.code, name: p.name, owner: f(p.owner), near: p.near })), [...r.known].sort((x, y) => x - y)]
  const unsure = (l, x) => { const m = new Map(l.flatMap((u, i) => u.tree.toks.map((t, k) => [t, `${i}:${k}`]))); return [...x.unsure].map(t => m.get(t)).sort() }
  for (let i = 0; i < a.length && !error; i++) if (all || i < resolve) {
    const what = `resolve ${a[i].doc || a[i].file}`; texts++
    if (exact) { check(what, () => found(v.resolve(a[i]), A), () => found(w.resolve(b[i]), B)); continue }
    let f; try { f = v.resolve(a[i]) } catch { crashed++; w.resolve(b[i]); continue }
    const d = resolutions(a, b, i, f, w.resolve(b[i])); if (d) loose ? unlike++ : error = `${what}: ${d}`
  }
  for (let n = 0; n < queries && !error; n++) {
    const i = next(resolve && next(5) ? resolve : a.length), u = a[i], x = b[i]; if (!u.tree.toks.length) continue
    const k = next(u.tree.toks.length), s = next(u.symbols.length || 1), y = x.declAt.get(u.symbols[s]?.tok), scope = y && u.symbols[s].scope || u.context, near = y?.scope || x.context, what = `${u.doc || u.file}, token ${k} "${u.tree.toks[k].s}", symbol ${s} ${u.symbols[s]?.name}: `
    const child = (p, q) => p[1] === null && (u.tree.toks[k - 1]?.v === '.' || u.withs.some(z => k >= z.a && k < z.b)) // `with A.B` makes B visible in the children of A
    if (exact) {
      check(`${what}name`, () => name(v.nameAt(u, k), A), () => name(w.nameAt(x, k), B), child)
      check(`${what}plain name`, () => name(v.nameAt(u, k, undefined, true), A), () => name(w.nameAt(x, k, null, true), B), child)
    }
    check(`${what}withed`, () => [...v.withed(u)], () => [...w.withed(x)])
    check(`${what}lookup`, () => v.lookup(u.tree.toks[k].s, scope, u)?.map(A) ?? null, () => w.lookup(u.tree.toks[k].s, near, x)?.map(B) ?? null, (p, q) => p === null || !exact && more(p[0], q) || more(p, q))
    if (!next(4)) check(`${what}visible`, () => exact ? v.visible(u, k).map(A) : v.visible(u, k).filter(s => !s.handler).map(s => s.lower), // the names of occurrences ended too late
      () => w.visible(x, k).map(exact ? B : s => s.lower), more)
    if (y) for (const f of ['follow', 'typeOf']) check(what + f, () => A(v[f](u.symbols[s])), () => B(w[f](y)), more)
    if (y) check(`${what}members`, () => v.membersOf(u.symbols[s]).map(A), () => w.membersOf(y).map(B), more)
    if (u.tree.toks[k].v === '(') check(`${what}arguments`, () => v.args(u.tree.toks, k), () => New.argsAt(x.tree.toks, k))
  }
  if (exact) check('unsure', () => unsure(a, v), () => unsure(b, w))
  return { error, crashed, texts, unlike }
}
