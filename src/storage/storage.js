// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada text written into projects from here: Apache-2.0 WITH LLVM-exception, see LICENSING.md.
// One interface for folders and Git hosts: open, changes, commit. What belongs where, what has to be written and how versions
// are merged is decided in Ada (ada/storage); reading and writing is left to a place (folder.js, hosts.js).
import { load } from '../core/ada.js'
import { format } from '../ada/format.js'
import { storedFiles, hosters, readLock, LOCK } from '../platform/delivery.js'
import { planned } from '../platform/alire.js'
import { TARGETS, PROFILES, presetCrates } from '../platform/targets.js'
import { StoreProblem } from './problem.js'
export { StoreProblem }

let derive = storedFiles
/**
 * Which derived files are stored along with the packages: f(project) -> { path: text } or a promise of it. Without f: those of ada/delivery.
 * Paths count from the folder of the project, with a leading "/" from the top of the repository. A file is written if it is missing or
 * still as derived from the stored settings; one that somebody edited stays, unless given as { text, always: true }.
 * In an edited alire.toml only targets, runtime and crates are brought up to date.
 */
export const setDerived = (f = storedFiles) => { derive = f }

const words = l => l.map(x => x.split(' ')[0]), HALS = TARGETS.map(t => t.hal)
const BOARDS = TARGETS.map(t => ({ id: t.id, hal: t.hal })), IGNORE = [...new Set([...HALS, ...PROFILES.flatMap(p => p.adapters), ...presetCrates(TARGETS.map(t => t.id), PROFILES.at(-1).id), ...words(TARGETS.flatMap(t => [...Object.values(t.runtimes), ...(t.alire ? [t.alire.compiler, ...Object.values(t.alire.runtimes)] : [])]))])]
const needs = s => [...new Set([...presetCrates(s.targets, s.runtime).filter(c => !HALS.includes(c)), ...s.crates])]
const canonical = docs => Object.fromEntries(Object.entries(docs).map(([id, t]) => [id, format(t)]))
const settingsOf = p => ({ targets: [...p.targets], runtime: p.profile, crates: [...p.crates], ci: { ...p.ci }, lock: planned(p) }), facts = s => s && { targets: s.targets, runtime: s.runtime, crates: s.crates }
const projectOf = (name, docs, s) => ({ name, docs, targets: TARGETS.map(t => t.id).filter(t => s.targets.includes(t)), profile: s.runtime, crates: [...s.crates], ...(Object.keys(s.ci || {}).length && { ci: { ...s.ci } }), ...(s.lock?.length && { lock: { crates: s.lock } }) })
const entries = o => JSON.stringify(Object.entries(o || {}).sort(([a], [b]) => a < b ? -1 : 1))
const sameSettings = (a, b) => entries(a.ci) === entries(b.ci) && JSON.stringify(a.lock || []) === JSON.stringify(b.lock || []) && ['targets', 'runtime', 'crates'].every(k => String([].concat(a[k]).sort()) === String([].concat(b[k]).sort()))
const top = (root, name) => name.startsWith('/') ? name.slice(1) : root ? `${root}/${name}` : name

/** Folders of a place that hold a project, programs first: [{ root, program }] */
export async function projects(place, root = '') { const m = await load('storage'), seen = await place.list(root); return { seen, list: m.call('projects', { paths: seen.paths }) } }
export const address = async text => {
  const a = (await load('storage')).call('address', { text }); try { if (a.rest) a.rest = decodeURIComponent(a.rest) } catch { /* a "%" that is no escape: the name has it */ } return a
}
export const branchProblem = async name => (await load('storage')).call('branch', { name })

export class Storage {
  constructor(place, root = '', name = 'Project') { this.place = place; this.root = root; this.name = name }

  /** Reads the project -> { project, base, settings, notes, … }. base is what the place holds, for later comparisons. */
  async open() {
    const m = await load('storage'), also = (await hosters()).map(x => x.path), seen = await this.place.list(this.root, also), paths = seen.paths, got = await this.place.read(m.call('wanted', { paths, root: this.root }), seen), ci = (await this.place.read(also, seen)).files, plan = top(this.root, LOCK), kept = (await this.place.read([plan], seen)).files, lock = await readLock(kept[plan])
    const r = m.call('read', { paths, root: this.root, name: this.name, ...got, boards: BOARDS, profiles: PROFILES.map(p => p.id), ignore: IGNORE })
    const raw = r.docs, docs = Object.fromEntries(Object.entries(raw).map(([id, t]) => [id, t.replace(/\r\n/g, '\n')])), project = projectOf(r.name, docs, { ...r.settings, ci, lock })
    if (this.root) project.folder = this.root
    return { project, base: { ...docs }, settings: settingsOf(project), notes: r.notes, unreadable: r.unreadable, raw, paths: r.paths, sources: r.sources, exists: paths, seen: { ...seen, files: { ...got.files, ...ci, ...kept } } }
  }

  /** What another program or person has changed since `base` was read -> what open() returns, or null. */
  async moved(base, settings, now = null) {
    now ||= await this.open(); const a = canonical(base), b = canonical(now.base)
    const bad = Object.entries(now.unreadable).find(([id]) => !id || (a[id] !== undefined && b[id] === undefined))     // nobody has removed it
    if (bad) throw new StoreProblem('unreadable', `${bad[1]} is not UTF-8 text. Save it as UTF-8 and try again. Nothing was changed.`)
    if (Object.keys(a).length && !Object.keys(b).length) throw new StoreProblem('missing', 'The packages of this project are gone from where it is stored. Nothing was changed there, and the draft stays in this browser.')      // no merge that empties the project
    return Object.keys({ ...a, ...b }).some(id => a[id] !== b[id]) || !sameSettings(settings, now.settings) ? now : null
  }

  /** What storing the project would write -> { files: [{ path, action, text }], ci }. base is null for a project that is not stored here yet. */
  async changes(project, base, settings, now) {
    const m = await load('storage'), mine = facts(settingsOf(project)), was = base ? { ...project, targets: settings.targets, profile: settings.runtime, crates: settings.crates, ci: settings.ci || {}, lock: { crates: settings.lock || [] } } : null
    const derived = await derive(project), before = was ? await derive(was) : {}, there = await this.place.read([...new Set([...Object.keys(derived), ...Object.keys(before)].map(n => top(this.root, n)))], now.seen)
    Object.assign(now.seen.files, there.files)
    const args = { root: this.root, sources: base ? now.sources : 'src', paths: base ? now.paths : {}, now: canonical(project.docs), base: base ? canonical(base) : {}, raw: now.raw, stored: base ? there.files : {}, exists: [...new Set([...now.exists, ...Object.keys(there.files), ...there.unreadable])], derived, was: before, settings: mine, before: facts(settings) || mine, needs: needs(mine), needed: settings ? needs(settings) : [] }
    let r = m.call('plan', args); if (r.problem && !base) r = m.call('plan', { ...args, same: { ...there.files, ...(await this.place.read(r.problem, now.seen)).files } })      // left from an attempt that failed half way?
    if (r.problem) throw new StoreProblem('other', `${r.problem.slice(0, 3).join(', ')} ${r.problem.length > 1 ? 'are' : 'is'} there already. Nothing was written. ${base ? 'Rename the package, or remove the file.' : 'Open the project that is there, or choose an empty place.'}`)
    // The CI files as they are from now on: written now, or left as they were.
    for (const f of r.files) if (f.path in (project.ci || {})) there.files[f.path] = f.text
    return { files: r.files, ci: Object.fromEntries(Object.keys(project.ci || {}).map(p => [p, there.files[p] ?? project.ci[p]])) }
  }

  /** Stores the project -> { files, head, ci }, or { moved } with the other version if that has to be merged first. Nothing is ever overwritten unseen. begin() is called before the first write and may throw. */
  async commit(project, base, settings, { message, branch, begin } = {}) {
    for (let turn = 1; ; turn++) {
      const now = await this.open(), moved = base && await this.moved(base, settings, now); if (moved) return { moved }
      const { files, ci } = await this.changes(project, base, settings, now); if (!files.length) return { files, head: now.seen.head, ci }
      begin?.()
      try { return { files, ...await this.place.write(files, { message, branch }, now.seen), ci } } catch (e) { if (e.kind !== 'moved' || turn === 3) throw e }
    }
  }
}

/** Three versions become one -> { project, conflicts, theirs }. choices: { key of a conflict: 'ours' | 'theirs' } */
export async function merge(project, base, settings, theirs, choices = {}) {
  const m = await load('storage'), a = canonical(base), b = canonical(project.docs), c = canonical(theirs.base), at = (o, id) => o[id] ?? null
  const r = m.call('merge', { docs: [...new Set([...Object.keys(b), ...Object.keys(a), ...Object.keys(c)])].map(id => ({ id, base: at(a, id), ours: at(b, id), theirs: at(c, id) })), settings: { base: settings, ours: settingsOf(project), theirs: theirs.settings }, choices })
  return { project: { ...projectOf(project.name, r.docs, r.settings), ...(project.folder && { folder: project.folder }) }, conflicts: r.conflicts, theirs: r.theirs }
}
