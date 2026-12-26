// SPDX-License-Identifier: AGPL-3.0-or-later
// What the compiler gets for one target, and where its messages belong in the project.
// A place is kept as a token: the view lays the source out anew for every width, the tokens stay.
import { lex } from '../../src/ada/syntax.js'
import { format } from '../../src/ada/format.js'
import { docInfo, fileName } from '../../src/platform/project.js'
import { loaded } from '../../src/platform/alire.js'

/** -> { app: { file: text }, main, docs: { file: document }, crates, absent }; the text is the stored one, not the one on screen. library: for crates from Alire; absent: those known by name only. */
export function program(project, tid, library = { crates: [] }) {
  const app = {}, docs = {}; let main = null
  for (const [id, text] of Object.entries(project.docs)) {
    const i = docInfo(id); if (i.board && i.board !== tid) continue
    const f = fileName(i.name, i.part); app[f] = format(text); docs[f] = id
    if (i.part === 'body' && (i.name === 'main' || (!main && i.name === project.name.toLowerCase()))) main = f.slice(0, -4)
  }
  const crates = loaded(project, library), absent = project.crates.filter(n => ![...crates, ...library.crates].some(c => c.name === n))
  return { app, main, docs, crates, absent }
}
/** A message of the compiler -> a problem of the IDE; null for a warning about something outside the project. */
export function place(prog, m, tid) {
  const gone = prog.absent?.length && /^file "\S+" not found$/.test(m.msg), p = { severity: m.severity, msg: gone ? `${m.msg}. The sources of ${prog.absent.join(', ')} are not here` : m.msg, code: 'compiler', targets: [tid], ...(m.rule && { rule: m.rule }) }
  if (m.crate) return m.severity === 'error' ? { ...p, msg: `crate ${m.crate}: ${m.msg}`, code: 'crate-source', crate: m.crate, ...usedAt(prog, m.crate) } : null
  if (!prog.docs[m.file]) return m.severity === 'error' ? { ...p, msg: `${m.file}:${m.line}: ${m.msg}`, doc: prog.docs[prog.main + '.adb'], tok: 0 } : null
  const text = prog.app[m.file], lines = text.split('\n'), line = lines[m.line - 1] || ''
  // With -gnatW8 GNAT counts characters; JavaScript counts those beyond U+FFFF twice.
  const col = [...line].slice(0, m.col - 1).join('').length
  const at = lines.slice(0, m.line - 1).reduce((s, l) => s + l.length + 1, 0) + col, toks = lex(text).toks
  return { ...p, doc: prog.docs[m.file], tok: Math.max(0, toks.findLastIndex(t => t.from <= at)) }
}
/** Does the program need a runtime with tasks? Looks at the words, so that it is known before anything is compiled. */
export const tasking = prog => Object.values(prog.app).some(text => {
  const w = lex(text).toks.map(t => t.s.toLowerCase())
  return w.some((x, i) => ['task', 'protected', 'delay', 'entry', 'select'].includes(x) || (w[i + 1] === '.' && ({ ada: ['real_time', 'interrupts', 'synchronous_task_control', 'execution_time', 'task_identification'], machine: ['tasking'] })[x]?.includes(w[i + 2])))
})
/** Where the project names a unit of this crate, or of one that needs it. */
function usedAt(prog, crate) {
  const files = prog.crates.filter(c => c.name === crate || c.requires.includes(crate)).flatMap(c => Object.keys(c.specs))
  for (const [f, text] of Object.entries(prog.app)) { const T = lex(text).toks; for (let i = 0; i < T.length; i++) if (T[i].v === 'with') { let n = '', k = i + 1; while (T[k] && !/^[;,]$/.test(T[k].v)) n += T[k++].v; if (files.includes(fileName(n, 'spec'))) return { doc: prog.docs[f], tok: i + 1 } } }
  return { doc: prog.docs[prog.main + '.adb'], tok: 0 }
}
/** The same finding for several targets is one problem. */
export function merge(list, p) {
  const same = list.find(x => x.doc === p.doc && x.tok === p.tok && x.msg === p.msg && x.severity === p.severity)
  if (!same) list.push(p); else for (const t of p.targets) if (!same.targets.includes(t)) same.targets.push(t)
}
/** Errors of the analysis that do not keep the compiler from having the last word. The others mean that there is no program yet, or not for this target. */
const DOUBTFUL = new Set(['undefined', 'no-member', 'no-param', 'missing-with', 'range', 'pure', 'duplicate'])
export const doubtful = p => DOUBTFUL.has(p.code)
const bytes = n => `${n.toLocaleString('en')} ${n === 1 ? 'byte' : 'bytes'}`
/** Why an image cannot work on the board although it was linked, or null. */
export function misfit(r, t) {
  const over = [['flash', r.flash, t.flash], ['RAM', r.ram, t.ram]].find(([, n, max]) => n > max)
  if (over) return `The program needs ${bytes(over[1])} of ${over[0]}. The ${t.short} has ${bytes(over[2])}.`
  // Under light-tasking only the start procedure is known to run on that stack; tasks bring their own, which count as RAM.
  const start = /^(main|_ada_.*)$/, main = r.frames.find(f => start.test(f.name)), f = r.tasks && main?.size > r.stack ? main : r.frames[0]
  const free = r.tasks && f !== main ? t.ram : r.stack ?? t.ram - r.ram; if (!f || f.size <= free) return null
  const who = f.name && (start.test(f.name) ? 'The start procedure' : f.name.replace(/TKB$/, '').replace(/(\.\d+|__\d+)$/, '').replace(/__/g, '.').replace(/(^|[._])([a-z])/g, (m, a, b) => a + b.toUpperCase()))
  return `${who || 'One subprogram'} needs ${bytes(f.size)} of stack for its variables. The ${t.short} has ${bytes(free)} for the stack.${r.ram + f.size < t.ram ? ' Declare large variables in a package instead.' : ''}`
}
