// SPDX-License-Identifier: AGPL-3.0-or-later
// Shows what subprograms cost: lines for the hover, and the list "Costs". The figures are those of the last build, see src/platform/costs.js.
import { h, plural } from './dom.js'
import { target } from '../platform/targets.js'
import { keys, measure, path } from '../platform/costs.js'
import { Image } from '../platform/disassembly.js'
import { popover, toast } from './overlays.js'

const num = n => n.toLocaleString('en'), bytes = n => `${num(n)} ${n === 1 ? 'byte' : 'bytes'}`
/** Something was edited, or built without success, since the figures were made. */
export const old = (app, tid) => app.stale || app.costs.get(tid)?.old

/** A new build has begun. Figures stay until there are newer ones, unless this target's build is simulated. */
export function begin(app, real) { app.reading.clear(); for (const [id, c] of app.costs) if (real(id)) c.old = true; else app.costs.delete(id) }
/** r: result of the compiler, prog: what it compiled, an: the analysis of the same sources. */
export async function note(app, tid, r, prog, an, alive) {
  app.reading.set(tid, null)
  try {
    const free = r.stack ?? target(tid).ram - r.ram, m = await measure(r.elf, an.worlds.get(tid), prog, free); if (!alive()) return
    app.reading.delete(tid); app.costs.set(tid, { ...m, main: prog.main, free, tasks: r.tasks, image: new Image(r, prog) })
  } catch (e) { if (!alive()) return; console.warn('costs', e); app.costs.delete(tid); app.reading.set(tid, e.message) }        // the program itself is fine
}
/** What the tabs say about targets whose figures are on their way or could not be made. */
export const pending = app => app.project.targets.filter(t => app.reading.has(t)).map(t => app.reading.get(t) === null
  ? h('p.dim.fine', { role: 'status' }, `The program for the ${target(t).short} is being read.`)
  : h('p.note', { role: 'status' }, `The program for the ${target(t).short} was built, but its costs and instructions could not be read. Press Check to try again. (${app.reading.get(t)})`))

const WHY = { recursion: s => `recursion in ${s}`, calls: s => `calls through an access value or dispatching in ${s}`, data: s => `variables whose size depends on data in ${s}`, stack: s => `${s} changes to another stack`, unknown: s => `instructions in ${s} that the IDE does not know` }
const reasons = (c, x) => x.why.filter(w => x.total !== null || w.what === 'recursion').map(w => WHY[w.what](c.all[w.at].title)).join('; ')
const depth = x => x.total === null ? 'no upper limit' : (x.atLeast ? 'at least ' : '') + num(x.total)
const into = d => { const l = [...new Set(d.into.map(s => s.title))]; return l.length ? `inlined into ${l[0]}${l.length > 1 ? ` and ${plural(l.length - 1, 'other')}` : ''}` : 'inlined' }
function figures(c, s) {
  const why = reasons(c, s), more = s.calls.length || s.total !== s.stack || s.atLeast
  return `stack ${s.dynamic ? 'at least ' : ''}${bytes(s.stack)}${more ? `, with calls ${depth(s)}${why && ` (${why})`}` : ''}${s.failing ? `, ${depth(s.failing)} if a check fails` : ''}; ${plural(s.instructions, 'instruction')}, ${bytes(s.size)}`
}
// Tasks. x: what a stack has to hold, k: { size, fits } of that stack. fits is said by the Ada module: yes, no, failing (only if a check fails), unknown.
const room = (c, x, k) => x.total === null ? `may need more than its ${bytes(k.size)} of stack: no upper limit (${reasons(c, x)})` : ({
  no: () => `needs ${depth(x)} ${x.total === 1 ? 'byte' : 'bytes'} of stack${x.atLeast ? ` (${reasons(c, x)})` : ''}, but has only ${num(k.size)}`,
  failing: () => `uses at most ${num(x.total)} of its ${bytes(k.size)} of stack, but ${depth(x.failing)} if a check fails`,
  yes: () => `uses at most ${num(x.total)} of its ${bytes(k.size)} of stack`,
  unknown: () => x.atLeast ? `uses at least ${num(x.total)} of its ${bytes(k.size)} of stack (${reasons(c, x)})` : `uses at most ${num(x.total)} of its ${bytes(k.size)} of stack; ${depth(x.failing)} if a check fails (${reasons(c, x.failing)})`,
}[k.fits]())
const several = (k, l) => l.length > 1 || k.count > 1 ? `${k.name}${k.count > 1 ? ` (${k.count} tasks)` : ''} ` : ''
/** The stacks of a declared task, or of the tasks of its type, as text. */
const stacks = (c, d) => !d.task ? [] : d.task.stacks.length ? d.task.stacks.map((k, _, l) => several(k, l) + room(c, d.task, k)) : ['the size of its stack could not be read from the program']
/** Tasks whose stack is too small for certain: names, for the panel "Build". */
export function overfull(app, tid) {
  const c = app.costs.get(tid); if (!c?.tasks || c.old) return null
  const l = [...new Set([...c.of.values()].flatMap(d => d.task?.stacks.filter(k => k.fits === 'no').map(k => k.name) || []))]; if (c.start?.fits === 'no') l.unshift('the start procedure')
  return l.length ? `The stack is too small for ${l.length > 3 ? `${l.slice(0, 3).join(', ')} and ${plural(l.length - 3, 'other')}` : l.join(', ').replace(/, ([^,]*)$/, ' and $1')}. See Costs.` : null
}

const absent = s => s.generic ? 'no instance of it in the program' : 'not in the program: not used, or optimised away'

/** For the name at token k of the shown source: one line for each selected target with a real build, or null. */
export function lines(app, k) {
  const out = []; let stale = false, code = null
  for (const tid of app.project.targets) {
    const c = app.costs.get(tid), w = app.analysis().worlds.get(tid); if (!w || !c) continue
    let s = app.refsIn(w, app.doc)?.get(k); if (!s || s.opaque) continue
    const all = keys(w); s = w.canonical(s); if (!all.has(s)) { s = w.follow(s); s = s && !s.opaque && w.canonical(s) }
    const d = s && c.of.get(all.get(s)); if (!d) continue
    const t = target(tid).short; stale ||= old(app, tid); if (d.own.length || d.into.length) code = all.get(s)
    if (!d.own.length) out.push([t, d.inlined ? into(d) : absent(s)])
    else d.own.slice(0, 4).forEach((x, i, l) => out.push([d.own.length > 1 ? `${t}, ${x.title}` : t, figures(c, x) + (i === l.length - 1 ? (d.own.length > l.length ? `; ${plural(d.own.length - l.length, 'more instance')} in Costs` : '') + (d.inlined ? `; also ${into(d)}` : '') : '')]))
    if (d.own.length && !s.generic) stacks(c, d).slice(0, 4).forEach(x => out.push([`${t}, task`, x]))
  }
  return out.length ? h('div.costs', { class: stale ? 'old' : '' }, out.map(([t, x]) => h('p', h('b', t + ': '), x)), stale && h('p.fine', 'Out of date: the source or the settings have changed. Press Check for new figures.'), code && h('p', h('button.link', { onclick: () => app.disassemble(code) }, 'Show disassembly'))) : null
}

/** What the mouse shows, for the keyboard. */
export function here(app, anchor) {
  const d = app.doc && app.describe(app.editor.pos); if (!d) return toast('Put the cursor on a name first.')
  const el = popover(anchor, 'About this name', d.dom); if (!el?.isConnected) return
  el.classList.add('about-name'); el.tabIndex = -1; el.focus()
}

const FITS = { yes: 'fits', no: 'too small', failing: 'too small if a check fails', unknown: 'not certain' }
/** Each task's stack against what it needs. all: the declarations of the project in the world w, with their keys. */
function tasks(app, c, all, w) {
  const rows = []
  if (c.start) rows.push(['The start procedure', null, c.start, { size: c.free, fits: c.start.fits }])
  for (const [s, k] of all) { const d = c.of.get(k); if (!d.task || s.generic || !d.own.length) continue
    const go = () => app.goto(w.completion.get(s) || s); if (d.task.stacks.length) for (const x of d.task.stacks) rows.push([x.name + (x.count > 1 ? ` (${x.count} tasks)` : ''), go, d.task, x]); else rows.push([path(s), go, d.task, null]) }
  const fails = rows.some(r => r[2].failing), saved = c.start?.saved ?? rows[0]?.[2].saved
  return rows.length ? [h('table.cost', { id: 'stacks' }, h('caption', 'Stack of each task, in bytes'), h('thead', h('tr', ['Task', 'Has', 'Needs', fails && 'If a check fails', 'Result', 'Why not certain'].filter(Boolean).map(x => h(/^(Has|Needs|If)/.test(x) ? 'th.n' : 'th', { scope: 'col' }, x)))),
    h('tbody', rows.map(([name, go, x, k]) => h('tr', h('td', go ? h('button.link', { onclick: go }, name) : name), h('td.n', k ? num(k.size) : 'not known'), h('td.n', depth(x)), fails && h('td.n', x.failing ? depth(x.failing) : ''), h('td', { class: k?.fits === 'no' || k?.fits === 'failing' ? 'short' : '' }, k ? FITS[k.fits] : 'not compared'), h('td.dim', reasons(c, x) || (x.failing ? reasons(c, x.failing) : '')))))),
    rows.some(r => r[3]?.fits === 'no') && h('p.note', 'A stack is too small. The program does not notice that: the task overwrites other variables. Give the task a larger Storage_Size, or make its variables smaller.'),
    h('p.dim.fine', `The needs include what the runtime adds to each task, and ${bytes(saved)} that an interrupt or a change of tasks saves there. Interrupt handlers are not included; they share a stack of their own, which is not compared. Tasks in crates are not listed.`)] : null
}

/** The tab "Costs". panel remembers the target that is shown. */
export function list(app, panel) {
  const ids = app.project.targets.filter(t => app.costs.has(t)), late = pending(app); if (!ids.length) return late.length ? late : h('p.empty', 'Press Check. The costs are taken from the compiled program, so there are none for simulated builds.')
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
  return [late, ids.length > 1 && h('div.monbar', h('div.seg', { role: 'group', 'aria-label': 'Board' }, ids.map(id => h('button', { 'aria-pressed': String(id === tid), onclick: () => { panel.costsOf = id; panel.render() } }, target(id).short)))),
    old(app, tid) && h('p.note', 'Out of date: the source or the settings have changed since this build. Press Check for new figures.'),
    c.tasks ? tasks(app, c, all, w) : h('p.dim.fine', `The ${t} has ${bytes(c.free)} for the stack. Interrupts come on top of these figures.`),
    !c.tasks && most > c.free && h('p.note', `The start procedure may need ${bytes(most)} of stack. That is more than there is.`),
    h('table.cost', { id: 'costs' }, h('thead', h('tr', ['Subprogram', 'Stack', 'With calls', fails && 'If a check fails', 'Instructions', 'Bytes', 'Deepest path'].filter(Boolean).map((x, i, l) => h(i && i < l.length - 1 ? 'th.n' : 'th', { scope: 'col' }, x)))),
      h('tbody', rows.map(r => r.x ? h('tr', name(r), h('td.n', (r.x.dynamic ? 'at least ' : '') + num(r.x.stack)), h('td.n', depth(r.x)), fails && h('td.n', r.x.failing ? depth(r.x.failing) : ''), h('td.n', num(r.x.instructions)), h('td.n', num(r.x.size)),
        h('td.dim', [r.x.path.slice(1).map(i => c.all[i].title).join(' › '), reasons(c, r.x)].filter(Boolean).join('; '), r.d.inlined && `${r.x.path.length > 1 || r.x.why.length ? '; ' : ''}also ${into(r.d)}`)) :
        h('tr', name(r), h('td.dim', { colspan: fails ? 6 : 5 }, r.say)))))]
}
export const available = app => app.project.targets.some(t => app.costs.has(t) || app.reading.has(t))
