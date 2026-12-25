// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// A project is a set of packages plus at most one library-level procedure.
// File names, project files and manifests are derived, never edited.
import { declare, World, PREDEFINED } from '../ada/model.js'
import { unitOfFile } from './names.js'
import { TARGETS, INDEX, target, rank, effective, presetCrates } from './targets.js'

const cache = new Map()
/** Declaration pass, cached by text: most units do not change between two analyses. */
export function unitOf(src, meta) {
  const key = (meta.doc || meta.crate + '/' + meta.file)
  const c = cache.get(key)
  if (c && c.src === src) return c.unit
  const unit = declare(src, meta); cache.set(key, { src, unit }); return unit
}

export { fileName } from './names.js'
export const docId = (name, part, board = null) => `${name.toLowerCase()}${board ? '@' + board : ''}#${part}`
export const docInfo = id => { const m = /^([^@#]+)(?:@(\w+))?#(spec|body)$/.exec(id); return { name: m[1], board: m[2] || null, part: m[3] } }

/** Library entry -> documents: { id: text }. */
export function importProject(p) {
  const docs = {}
  for (const [f, text] of Object.entries(p.src)) docs[docId(unitOfFile(f), f.endsWith('s') ? 'spec' : 'body')] = text
  for (const [b, files] of Object.entries(p.boards)) for (const [f, text] of Object.entries(files)) docs[docId('board', f.endsWith('s') ? 'spec' : 'body', b)] = text
  return docs
}

/**
 * Analyse the project for every selected target.
 * project: { name, docs, targets, profile, crates }, library: data/library.json
 */
/** One unit the analysis stumbles over must not take the others down with it. */
const guarded = (f, u) => { try { return f() } catch (e) { if (!u.tree.errors.length) console.warn(`Analysis of ${u.doc} failed`, e); return null } }

export function analyse(project, library) {
  const wanted = new Set([...presetCrates(project.targets, project.profile), ...project.crates])
  const crateUnits = library.crates.map(c => ({ c, units: Object.entries(c.specs).map(([file, src]) => unitOf(src, { crate: c.name, file, part: 'spec', origin: 'crate' })) }))
  const units = new Map()
  for (const [id, src] of Object.entries(project.docs)) units.set(id, unitOf(src, { doc: id, ...docInfo(id), board: docInfo(id).board, origin: 'project' }))

  const worlds = new Map(), problems = new Map()
  const add = (id, p, t) => {
    const l = problems.get(id) || problems.set(id, []).get(id)
    const same = l.find(x => x.from === p.from && x.msg === p.msg)
    if (same) { if (t && !same.targets.includes(t)) same.targets.push(t) } else l.push({ severity: 'error', ...p, doc: id, targets: t ? [t] : [] })
  }
  // What is wrong inside a Board variant concerns its own target, and only while that is selected.
  const place = (id, p) => { const b = docInfo(id).board; if (!b || project.targets.includes(b)) add(id, p, b) }
  for (const [id, u] of units) for (const e of u.tree.errors) place(id, { from: e.from, to: e.to, msg: e.msg, code: 'syntax' })

  // The project view knows packages and one procedure; text may not contradict that.
  for (const [id, u] of units) if (!u.tree.errors.length) {
    const i = docInfo(id), isMain = i.name === 'main' || i.name === project.name.toLowerCase(), want = isMain ? 'procedure' : i.part === 'body' ? 'package body' : 'package'
    const title = i.name.replace(/(^|[._])([a-z])/g, (m, a, b) => a + b.toUpperCase())
    if (!u.main) place(id, { from: 0, to: 0, code: 'unit', msg: `this has to hold ${want} ${title}` })
    else if (u.main.kind !== (isMain ? 'subprogram' : 'package') || (!isMain && u.main.part !== i.part && !u.main.instance)) add(id, { from: u.main.from, to: u.main.to, code: 'unit', msg: isMain ? `${title} has to be the project's one procedure` : `only packages may be added here; subprograms go inside ${title}` })
    else if (isMain && (u.main.function || u.main.params?.length || u.main.generic || u.main.instance || u.main.part !== 'body')) place(id, { from: u.main.from, to: u.main.to, code: 'unit', msg: `${title} is where the program starts: a procedure with a body and without parameters` })
    else if (u.name.toLowerCase() !== i.name) add(id, { from: u.main.from, to: u.main.to, code: 'unit', msg: `this is ${want} ${title}; rename it with F2 so that everything follows` })
    const extra = u.tree.items.filter(x => !/^(with|use|pragma|error)$/.test(x.kind))[1]
    if (extra) add(id, { from: u.tree.toks[extra.a].from, to: u.tree.toks[extra.a].to, code: 'unit', msg: 'one package at a time: add another one in the package list' })
  }

  const available = new Set(library.crates.map(c => c.name))
  for (const tid of project.targets) {
    const t = target(tid), prof = effective(t, project.profile)
    const inWorld = c => wanted.has(c.name) && (!/_hal$/.test(c.name) || c.name === t.hal) && !(c.name === 'machine_tasking' && rank(prof) < 1)
    const list = [...units.values()].filter(u => !u.board || u.board === tid)
    const w = new World([...list, ...crateUnits.filter(x => inWorld(x.c)).flatMap(x => x.units)], t)
    w.opaqueUnits = new Set(project.crates.filter(c => !available.has(c)).map(c => c.replace(/_/g, '.')).concat(project.crates))
    w.elsewhere = new Map(crateUnits.filter(x => !inWorld(x.c)).flatMap(x => x.units.map(u => [u.name?.toLowerCase(), x.c.name])))
    w.refs = new Map(); worlds.set(tid, w)
    for (const u of list) {
      const r = guarded(() => w.resolve(u), u) || { refs: new Map(), problems: [], usedWiths: new Set(), known: new Set() }; w.refs.set(u.doc, r)
      const lost = r.problems.filter(p => p.code === 'no-unit').map(p => p.name.toLowerCase())
      for (const p of r.problems) {
        // The missing unit is reported once, not again wherever its name is used.
        if (p.code === 'no-member' && p.owner?.full && lost.some(n => (n + '.').startsWith(`${p.owner.full}.${u.src.slice(p.from, p.to)}.`.toLowerCase()))) continue
        if (p.code === 'no-unit' && w.elsewhere.has(p.name.toLowerCase())) {
          const c = w.elsewhere.get(p.name.toLowerCase()), other = TARGETS.find(x => x.hal === c)
          p.msg = c === 'machine_tasking' ? `"${p.name}" needs the light-tasking runtime` : other ? `"${p.name}" exists only on ${other.name}` : `"${p.name}" is in crate ${c}, which this project does not use`
          p.code = c === 'machine_tasking' ? 'runtime' : other ? 'other-target' : 'crate'; p.crate = c
        }
        add(u.doc, p, tid)
      }
      for (const p of runtimeChecks(u, u.board ? prof : project.profile)) add(u.doc, p, tid)
      for (const p of guarded(() => [...completionChecks(u, w), ...duplicates(u, w), ...purity(u, w)], u) || []) add(u.doc, p, tid)
    }
    for (const p of missingBoard(project, tid, units)) add(p.doc, p, tid)
    for (const c of project.crates) { const x = INDEX.find(e => e.name === c); if (x?.only && !x.only.includes(tid)) add([...units.keys()].find(d => /^main#/.test(d) || docInfo(d).name === project.name.toLowerCase()) || [...units.keys()][0], { from: 0, to: 0, code: 'crate-target', crate: c, msg: `crate ${c} does not support ${t.short}: ${x.why}` }, tid) }
  }
  // Unused with clauses count only when no target needs them.
  for (const [id, u] of units) {
    if (u.tree.errors.length || !u.name) continue
    const ws = [...worlds.values()].filter(w => w.refs.has(id)); if (!ws.length) continue
    for (const x of u.withs) if (!ws.some(w => usesUnit(w, u, x))) add(id, { from: u.tree.toks[x.a].from, to: u.tree.toks[x.b - 1].to, msg: `with ${x.name} is not used`, severity: 'warning', code: 'unused-with', name: x.name }, null)
  }
  unusedDecls(units, worlds, add)
  for (const l of problems.values()) {
    for (const p of l) if (p.targets.length === worlds.size) p.everywhere = true
    // Follow-up errors hide behind the syntax error that caused them.
    if (l.some(p => p.code === 'syntax')) l.splice(0, l.length, ...l.filter(p => p.code === 'syntax'))
    l.sort((a, b) => a.from - b.from)
  }
  return { project, units, worlds, problems }
}

function usesUnit(w, u, x) {
  const name = x.name.toLowerCase(), first = name.split('.')[0]
  const T = u.tree.toks
  if (PREDEFINED.has(first) || !w.specs.has(name)) {
    const parts = name.split('.')
    const uses = v => v.tree.toks.some((t, k) => t.v === parts[0] && !(k >= x.a && k < x.b && v === u) && parts.every((p, i) => v.tree.toks[k + i * 2]?.v === p) && !v.withs.some(y => k >= y.a && k < y.b))
    return uses(u) || (u.part === 'spec' && [...w.bodies.values()].some(b => b.name?.toLowerCase() === u.name.toLowerCase() && uses(b)))
  }
  const main = w.specs.get(name).main
  const inUnit = v => { const r = w.refs.get(v.doc); if (!r) return false; for (const [k, s] of r.refs) if (s === main && !v.withs.some(y => k >= y.a && k < y.b)) return true; return false }
  if (inUnit(u)) return true
  // A with clause on a spec also serves the body and the child packages.
  const own = u.name.toLowerCase()
  return u.part === 'spec' && [...w.bodies.values(), ...w.specs.values()].some(b => b !== u && b.origin === 'project' && b.name && (b.name.toLowerCase() === own || b.name.toLowerCase().startsWith(own + '.')) && !b.withs.some(y => y.name.toLowerCase() === name) && inUnit(b)) && T.length > 0
}

/** Constructs the chosen runtime cannot run. */
function runtimeChecks(u, profile) {
  const T = u.tree.toks, out = [], tasking = rank(profile) >= 1
  T.forEach((t, k) => {
    if (t.k !== 'kw') { if (t.v === 'text_io' && T[k - 2]?.v === 'ada' && u.withs.some(w => k >= w.a && k < w.b)) out.push({ from: T[k - 2].from, to: t.to, severity: 'warning', code: 'text-io', msg: 'Ada.Text_IO is a debug-probe channel here and will not reach the serial monitor' }); return }
    if (!tasking && ((t.v === 'task' || t.v === 'protected') && T[k + 1]?.v !== 'body' && T[k - 1]?.v !== 'end') ) out.push({ from: t.from, to: t.to, code: 'runtime', msg: `${t.v === 'task' ? 'tasks need' : 'protected objects need'} the light-tasking runtime` })
    if (!tasking && t.v === 'delay' && T[k + 1]?.v !== 'until') out.push({ from: t.from, to: t.to, code: 'runtime', msg: '"delay" needs the light-tasking runtime; without it, use Board.Delays.Delay_Ms' })
    if (!tasking && t.v === 'until') out.push({ from: T[k - 1].from, to: t.to, code: 'runtime', msg: '"delay until" needs the light-tasking runtime' })
  })
  for (const w of u.withs) if (rank(profile) < 2 && /^ada\.finalization/i.test(w.name)) out.push({ from: T[w.a].from, to: T[w.b - 1].to, code: 'runtime', msg: `${w.name} needs the embedded runtime` })
  for (const w of u.withs) if (!tasking && /^ada\.(real_time|synchronous_task_control)/i.test(w.name)) out.push({ from: T[w.a].from, to: T[w.b - 1].to, code: 'runtime', msg: `${w.name} needs the light-tasking runtime` })
  return out
}

/** Every declaration that needs a body has one, and every body matches. */
function completionChecks(u, w) {
  const out = []
  if (u.main?.kind === 'package' && u.part === 'body') { const spec = w.specs.get(u.name.toLowerCase()); if (spec && !spec.tree.errors.length && !needsBody(w, spec)) out.push({ from: u.main.from, to: u.main.to, code: 'extra-body', msg: `package ${u.name} declares nothing that needs a body` }) }
  if (u.main?.kind !== 'package' || u.part !== 'spec' || u.main.instance || !u.main.members) return out
  const body = w.bodies.get(u.name.toLowerCase())
  for (const s of u.main.members.all) {
    if (/^(subprogram|task|protected)$/.test(s.kind) && s.part === 'spec' && !s.complete && !s.abstract && !s.instance && !s.item.renames && !w.completion.has(s) && !imported(s)) {
      out.push({ from: s.from, to: s.to, code: 'no-body', sym: s, msg: body ? `"${s.name}" has no matching body` : `package ${u.name} needs a body for "${s.name}"` })
    }
  }
  return out
}
/** Does the spec declare anything that a body has to complete? */
export function needsBody(w, spec, except = null) {
  if (!spec.main?.members || spec.tree.toks.some(t => t.v === 'elaborate_body')) return true
  const inside = m => m.all.some(s => s !== except && ((s.kind === 'subprogram' && s.part === 'spec' && !s.complete && !s.abstract && !s.instance && !s.item?.renames && !s.formal && !imported(s)) || ((s.kind === 'task' || s.kind === 'protected') && s.part === 'spec') || (s.kind === 'package' && s.members && !s.instance && inside(s.members)) || (s.kind === 'type' && !s.def && !s.scope.decls.get(s.lower).some(x => x.def))))
  return inside(spec.main.members)
}
/** Two declarations of one name where only one is allowed. */
function duplicates(u, w) {
  const out = [], over = s => s.kind === 'subprogram' || s.kind === 'literal', T = s => s.unit.tree.toks
  const profile = s => (s.params || []).map(p => p.type ? T(p).slice(...p.type).map(t => t.v).join('') : '').join() + (s.function ? '>' + (s.type ? T(s).slice(...s.type).map(t => t.v).join('') : '') : '')
  const clash = (x, y) => w.canonical(x) !== w.canonical(y) && w.completion.get(x) !== y && w.completion.get(y) !== x && !(over(x) && over(y) && (x.kind !== y.kind || x.kind === 'literal' || profile(x) !== profile(y)))
  for (const sc of u.scopes) {
    const other = sc.owner && w.canonical(sc.owner) !== sc.owner && /package|protected|task/.test(sc.owner.kind) ? w.canonical(sc.owner).members : null
    for (const l of sc.decls.values()) for (const [i, s] of l.entries()) {
      if (s.kind === 'component' && s.item?.kind === 'plain' && l.length > 1) { if (i) out.push(s); continue }
      if (s.kind === 'label') continue
      if (l.slice(0, i).some(x => x.kind !== 'label' && clash(x, s)) || other?.decls.get(s.lower)?.some(x => clash(x, s))) out.push(s)
    }
  }
  return out.map(s => ({ from: s.from, to: s.to, code: 'duplicate', sym: s, msg: `"${s.name}" is already declared here` }))
}
/** A pure package may depend on pure packages only. */
function purity(u, w) {
  const level = x => { const T = x.tree.toks, e = T.findIndex(t => t.k === 'kw' && t.v === 'is'); return T.some((t, k) => (k < e || T[k - 1]?.v === 'pragma') && t.v === 'pure' && t.k === 'id') ? 2 : T.some((t, k) => (k < e || T[k - 1]?.v === 'pragma') && t.v === 'preelaborate' && t.k === 'id') ? 1 : 0 }
  const spec = w.specs.get(u.name?.toLowerCase()); if (!spec || u.main?.kind !== 'package') return []
  const own = level(spec); if (!own) return []
  return u.withs.filter(x => { const d = w.specs.get(x.name.toLowerCase()); return d && level(d) < own }).map(x => ({ from: u.tree.toks[x.a].from, to: u.tree.toks[x.b - 1].to, code: 'pure', msg: `${spec.name} is ${own === 2 ? 'Pure' : 'Preelaborate'}, but ${x.name} is not` }))
}
const imported = s => { const T = s.unit.tree.toks; for (let k = s.item.a; k < s.item.b; k++) if (T[k].v === 'import') return true
  // The older form: pragma Import (C, Name, "name");
  for (let k = s.item.b; k < T.length - 5; k++) if (T[k].v === 'pragma' && /^(import|interface)$/.test(T[k + 1].v)) for (let i = k + 3; i < T.length && T[i].v !== ';'; i++) if (T[i].v.toLowerCase() === s.lower && T[i].k !== 'num') return true
  return false }

function missingBoard(project, tid, units) {
  if (!Object.keys(project.docs).some(id => id.startsWith('board@')) || project.docs[docId('board', 'spec', tid)]) return []
  const doc = [...units.keys()][0]
  return [{ doc, from: 0, to: 0, code: 'no-board', msg: `package Board has no variant for ${target(tid).name}` }]
}

function unusedDecls(units, worlds, add) {
  const used = new Set()
  for (const w of worlds.values()) for (const [doc, r] of w.refs) for (const [k, s] of r.refs) if (units.get(doc)?.declAt.get(k) !== s && !units.get(doc)?.endNames.some(([t]) => t === k)) used.add(w.canonical(s))
  const w0 = [...worlds.values()]
  for (const u of units.values()) {
    if (u.tree.errors.length || u.board) continue
    for (const s of u.symbols) {
      if (!['object', 'subprogram', 'type'].includes(s.kind) || s.loop || s === u.main || s.instance) continue
      if (u.part !== 'body' || s.scope === u.context) continue
      if (w0.some(w => w.canonical(s) !== s || used.has(s))) continue
      add(u.doc, { from: s.from, to: s.to, severity: 'warning', code: 'unused', msg: `"${s.name}" is never used`, sym: s }, null)
    }
  }
}

/** Crates that every target of the project shares. */
const shared = p => [...new Set([...presetCrates(p.targets, p.profile), ...p.crates])].filter(c => !TARGETS.some(t => t.hal === c))
/** The shared crate: what the packages need, without a word about boards. */
export function manifest(p) {
  const name = p.name.toLowerCase()
  return `name = "${name}"\nversion = "0.1.0-dev"\ndescription = "${p.name.replace(/_/g, ' ')}, an Ada Machine project"\n\n[configuration]\ngenerate_c = false\n\n[[depends-on]]\n${shared(p).map(d => `${d} = "*"\n`).join('')}\n# Read by the IDE only\n# targets = ${JSON.stringify(p.targets)}\n# runtime = "${p.profile}"\n`
}
/** One derived crate per target: Alire cannot make a dependency depend on the board. */
export function boardManifest(p, tid) {
  const t = target(tid), name = `${p.name.toLowerCase()}_${tid}`, [compiler, version] = t.compiler.split(' '), rt = (t.runtimes[p.profile] || '').split(' '), out = p.crates.filter(c => INDEX.find(x => x.name === c)?.only?.includes(tid) === false)
  return `name = "${name}"\nversion = "0.1.0-dev"\ndescription = "${p.name.replace(/_/g, ' ')} on ${t.name}"\nexecutables = ["${name}"]\n\n[[depends-on]]\n${p.name.toLowerCase()} = "*"\n${t.hal} = "*"\n${compiler} = "=${version}"\n${/^\d/.test(rt[1] || '') ? `${rt[0]} = "=${rt[1]}"\n` : `${rt[0]} = "*"\n`}\n[[pins]]\n${p.name.toLowerCase()} = { path = "../.." }\n${/^\d/.test(rt[1] || '') ? '' : `${rt[0]} = { path = "../../${rt[0]}" }  # not in the Alire index\n`}${out.length ? `\n# Not supported here: ${out.join(', ')}\n` : ''}`
}
