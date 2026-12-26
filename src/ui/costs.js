// SPDX-License-Identifier: AGPL-3.0-or-later
// Shows what subprograms cost: lines for the hover, and the list "Costs". The figures are those of the last build, see src/platform/costs.js.
import { h, plural } from './dom.js'
import { target } from '../platform/targets.js'
import { keys, measure, path } from '../platform/costs.js'
import { popover, toast } from './overlays.js'

const num = n => n.toLocaleString('en'), bytes = n => `${num(n)} ${n === 1 ? 'byte' : 'bytes'}`
/** Something was edited, or built without success, since the figures were made. */
const old = (app, tid) => app.stale || app.costs.get(tid)?.old

/** Its programs are compiled, but the Ada module does not read them yet. */
const unread = tid => target(tid).costs === false
/** A new build has begun. Figures stay until there are newer ones, unless this target's build is simulated. */
export function begin(app, real) { for (const [id, c] of app.costs) if (real(id)) c.old = true; else app.costs.delete(id) }
/** r: result of the compiler, prog: what it compiled, an: the analysis of the same sources. */
export async function note(app, tid, r, prog, an, alive) {
  if (unread(tid)) return
  try {
    const m = await measure(r.elf, an.worlds.get(tid), prog); if (!alive()) return
    app.costs.set(tid, { ...m, main: prog.main, free: r.stack ?? target(tid).ram - r.ram, tasks: r.tasks })
  } catch (e) { console.warn('costs', e); if (alive()) app.costs.delete(tid) }        // the program itself is fine
}

const WHY = { recursion: s => `recursion in ${s}`, calls: s => `calls through an access value or dispatching in ${s}`, data: s => `variables whose size depends on data in ${s}`, stack: s => `${s} changes to another stack` }
const reasons = (c, x) => x.why.filter(w => x.total !== null || w.what === 'recursion').map(w => WHY[w.what](c.all[w.at].title)).join('; ')
const depth = x => x.total === null ? 'no upper limit' : (x.atLeast ? 'at least ' : '') + num(x.total)
const into = d => { const l = [...new Set(d.into.map(s => s.title))]; return l.length ? `inlined into ${l[0]}${l.length > 1 ? ` and ${plural(l.length - 1, 'other')}` : ''}` : 'inlined' }
function figures(c, s) {
  const why = reasons(c, s), more = s.calls.length || s.total !== s.stack || s.atLeast
  return `stack ${s.dynamic ? 'at least ' : ''}${bytes(s.stack)}${more ? `, with calls ${depth(s)}${why && ` (${why})`}` : ''}${s.failing ? `, ${depth(s.failing)} if a check fails` : ''}; ${plural(s.instructions, 'instruction')}, ${bytes(s.size)}`
}
const absent = s => s.generic ? 'no instance of it in the program' : 'not in the program: not used, or optimised away'

/** For the name at token k of the shown source: one line for each selected target with a real build, or null. */
export function lines(app, k) {
  const out = []; let stale = false
  for (const tid of app.project.targets) {
    const c = app.costs.get(tid), w = app.analysis().worlds.get(tid), none = unread(tid) && (app.costs.size || app.builds.get(tid)?.flash); if (!w || !c && !none) continue
    let s = app.refsIn(w, app.doc)?.get(k); if (!s || s.opaque) continue
    const all = keys(w); s = w.canonical(s); if (!all.has(s)) { s = w.follow(s); s = s && !s.opaque && w.canonical(s) }
    if (none) { if (s && all.has(s)) out.push([target(tid).short, 'costs are not available for RISC-V yet']); continue }
    const d = s && c.of.get(all.get(s)); if (!d) continue
    const t = target(tid).short; stale ||= old(app, tid)
    if (!d.own.length) out.push([t, d.inlined ? into(d) : absent(s)])
    else d.own.slice(0, 4).forEach((x, i, l) => out.push([d.own.length > 1 ? `${t}, ${x.title}` : t, figures(c, x) + (i === l.length - 1 ? (d.own.length > l.length ? `; ${plural(d.own.length - l.length, 'more instance')} in Costs` : '') + (d.inlined ? `; also ${into(d)}` : '') : '')]))
  }
  return out.length ? h('div.costs', { class: stale ? 'old' : '' }, out.map(([t, x]) => h('p', h('b', t + ': '), x)), stale && h('p.fine', 'Out of date: the source or the settings have changed. Press Check for new figures.')) : null
}

/** What the mouse shows, for the keyboard. */
export function here(app, anchor) {
  const d = app.doc && app.describe(app.editor.pos); if (!d) return toast('Put the cursor on a name first.')
  const el = popover(anchor, 'About this name', d.dom); if (!el?.isConnected) return
  el.classList.add('about-name'); el.tabIndex = -1; el.focus()
}

/** The tab "Costs". panel remembers the target that is shown. */
export function list(app, panel) {
  const missing = app.project.targets.filter(unread), gap = missing.length > 0 && h('p.note', `Costs are not available for the ${missing.map(t => target(t).short).join(' and the ')} yet. They cannot be read from RISC-V programs.`); if (missing.length === app.project.targets.length) return gap
  const ids = app.project.targets.filter(t => app.costs.has(t)); if (!ids.length) return [gap, h('p.empty', 'Press Check. The costs are taken from the compiled program, so there are none for simulated builds.')]
  const tid = ids.includes(panel.costsOf) ? panel.costsOf : ids[0], c = app.costs.get(tid), w = app.analysis().worlds.get(tid), names = new Map(), rows = [], seen = new Set()
  const all = [...keys(w)].filter(([, k]) => c.of.has(k) && !seen.has(k) && seen.add(k)); for (const [s] of all) { const p = path(s).toLowerCase(); names.set(p, (names.get(p) || 0) + 1) }
  const types = s => `(${(s.params || []).map(p => p.unit.tree.toks.slice(...p.type || [0, 0]).map(t => t.s).join('')).join(', ')})`
  for (const [s, k] of all) {
    const d = c.of.get(k), name = path(s) + (names.get(path(s).toLowerCase()) > 1 ? ' ' + types(s) : ''), go = () => app.goto(w.completion.get(s) || s)
    if (d.own.length) for (const x of d.own) rows.push({ name: d.own.length > 1 ? x.title : name, go, x, d }); else rows.push({ name, go, say: d.inlined ? into(d) : absent(s) })
  }
  const deep = r => !r.x ? -1 : r.x.total ?? Infinity
  rows.sort((a, b) => (deep(a) === deep(b) ? 0 : deep(b) - deep(a)) || !!b.x - !!a.x || a.name.localeCompare(b.name))
  const main = c.of.get([...keys(w)].find(([s]) => s === s.unit.main && s.kind === 'subprogram')?.[1])?.own[0], most = main && Math.max(main.total ?? 0, main.failing?.total ?? 0), t = target(tid).short, fails = rows.some(r => r.x?.failing)
  const name = r => h('td', h('button.link', { onclick: r.go }, r.name))
  return [gap, ids.length > 1 && h('div.monbar', h('div.seg', { role: 'group', 'aria-label': 'Board' }, ids.map(id => h('button', { 'aria-pressed': String(id === tid), onclick: () => { panel.costsOf = id; panel.render() } }, target(id).short)))),
    old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new figures.'),
    h('p.dim.fine', `${c.tasks ? 'The start procedure' : `The ${t}`} has ${bytes(c.free)} for the stack${c.tasks ? ', each task has its own' : ''}. Interrupts come on top of these figures.`),
    most > c.free && h('p.note', `The start procedure may need ${bytes(most)} of stack. That is more than there is.`),
    h('table.cost', { id: 'costs' }, h('thead', h('tr', ['Subprogram', 'Stack', 'With calls', fails && 'If a check fails', 'Instructions', 'Bytes', 'Deepest path'].filter(Boolean).map((x, i, l) => h(i && i < l.length - 1 ? 'th.n' : 'th', { scope: 'col' }, x)))),
      h('tbody', rows.map(r => r.x ? h('tr', name(r), h('td.n', (r.x.dynamic ? 'at least ' : '') + num(r.x.stack)), h('td.n', depth(r.x)), fails && h('td.n', r.x.failing ? depth(r.x.failing) : ''), h('td.n', num(r.x.instructions)), h('td.n', num(r.x.size)),
        h('td.dim', [r.x.path.slice(1).map(i => c.all[i].title).join(' › '), reasons(c, r.x)].filter(Boolean).join('; '), r.d.inlined && `${r.x.path.length > 1 || r.x.why.length ? '; ' : ''}also ${into(r.d)}`)) :
        h('tr', name(r), h('td.dim', { colspan: fails ? 6 : 5 }, r.say)))))]
}
export const available = app => app.project.targets.some(t => app.costs.has(t))
