// SPDX-License-Identifier: AGPL-3.0-or-later
// The programs to measure: every sample project for every target and runtime that the compiler in the browser can build,
// with the same crates that the IDE's own model sees, and the specs of the runtime from the compiler's library.
import { readFileSync } from 'node:fs'
import { gunzipSync } from 'node:zlib'
import { importProject, analyse, unitOf as declared } from '../../src/platform/project.js'
import { World } from '../../src/ada/model.js'
import { kitFor } from '../../src/compiler/driver.js'
import { unpack } from '../../src/compiler/tools.js'

const root = new URL('../../', import.meta.url), dec = new TextDecoder()
export const library = JSON.parse(readFileSync(new URL('data/library.json', root)))
const NAMES = { climate_station: 'Climate_Station', blink: 'Blink', two_tasks: 'Two_Tasks', spike1_pico: 'Spike1_Pico' }, CRATES = { climate_station: ['bme280'], spike1_pico: ['bme280'] }
/** The file name GNAT would want, but never shortened: what Libadalang's provider asks for. */
export function unitFile(text, spec = true) {
  const m = /^\s*(?:private\s+)?(?:package(?:\s+body)?|procedure|function)\s+([\w.]+)/im.exec(text.replace(/--.*$/gm, ''))
  return m && m[1].toLowerCase().replace(/\./g, '-') + (spec ? '.ads' : '.adb')
}
const packs = new Map()
export function pack(kit) { if (!packs.has(kit)) packs.set(kit, unpack(gunzipSync(readFileSync(new URL(`compiler/${kit}.pack.gz`, root))))); return packs.get(kit) }
/** Sources in the compiler's library, by unit: /rts is the runtime, /lib the crates with their generated configuration. */
export function sources(kit, folder, only = /\.ads$/) {
  const out = {}
  for (const [path, bytes] of pack(kit).map) if (path.startsWith(folder) && only.test(path)) { const t = dec.decode(bytes), f = unitFile(t, path.endsWith('s')); if (f) out[f] = t }
  return out
}

/** With `bare`, without the specs that the IDE's own library lacks: register definitions and generated configuration.
    -> { name, kit, files, own: names of the project's files, model: the IDE's World, unitOf: file -> the model's unit } */
export function worlds(bare = false) {
  const out = []
  for (const p of library.projects) for (const [target, profile] of [['pico', 'light'], ['pico', 'light-tasking'], ['uno', 'light']]) {
    const project = { name: NAMES[p.name] || p.name, docs: importProject(p), targets: [target], profile, crates: CRATES[p.name] || [] }
    if (!p.boards[target] || (p.name === 'two_tasks' && profile === 'light')) continue           // no variant of Board, or no tasks
    const an = analyse(project, library), model = an.worlds.get(target), kit = kitFor(target, profile), files = { ...(bare ? {} : sources(kit, '/lib/')), ...sources(kit, '/rts/') }, unitOf = new Map(), own = []
    for (const u of model.units) { const f = unitFile(u.src, u.part === 'spec'); files[f] = u.src; unitOf.set(f, u); if (u.origin === 'project') own.push(f) }
    out.push({ name: `${p.name}, ${target}, ${profile}`, kit, project, target, files, own, model, unitOf })
  }
  return out
}

/** Something larger: all crates of a board, specs and bodies, as if they were one project. */
export function crates(kit) {
  const files = { ...sources(kit, '/rts/'), ...sources(kit, '/lib/', /\.ad[sb]$/) }, own = Object.keys(sources(kit, '/lib/', /\.ad[sb]$/)), unitOf = new Map()
  for (const f of own) unitOf.set(f, declared(files[f], { doc: `${kit}/${f}`, part: f.endsWith('s') ? 'spec' : 'body', origin: 'project' }))
  const model = new World([...unitOf.values()], { id: kit }); model.refs = new Map(); for (const u of unitOf.values()) model.refs.set(u.doc, model.resolve(u))
  return { name: `crates, ${kit}`, kit, files, own, model, unitOf }
}
