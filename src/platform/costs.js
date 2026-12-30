// SPDX-License-Identifier: AGPL-3.0-or-later
// What each subprogram of the project costs on one target. The figures come from the linked program, by the Ada module "costs" in a worker;
// where the project declares subprograms comes from the module "language". This finds the answer again for a name in the source.
import { aside } from '../core/aside.js'
import { docInfo } from './project.js'

const short = file => file.replace(/^\/app\//, '')
const known = new WeakMap(), names = new WeakMap()
/** The subprograms and tasks a world's own units declare: Map of symbol -> key. A key stays the same while other parts of the source change. */
export function keys(w) {
  if (!known.has(w)) known.set(w, new Map(w.keys().map(([s, key, name]) => { names.set(s, name); return [s, key] })))
  return known.get(w)
}
/** Names from the unit down to a symbol that has a key, as written. */
export const path = s => names.get(s)

/** prog: what program() gave the compiler. -> [{ key, name, places, instance, task }]; lines are those the compiler saw. */
export function declarations(w, prog) {
  const files = new Map(Object.entries(prog.docs).map(([f, d]) => [d, { name: f, text: prog.app[f] }]))
  return w.declared(u => files.get(u.doc))
}

/** elf: the linked program, room: bytes for the stack of the start procedure. Tasks also get their stacks, and start says what that procedure needs if there are tasks (ada/costs/costs.ads).
 * -> { of: Map of key -> { own: [subprogram], inlined, into: [subprogram], task, code, places, place }, all: [subprogram], start }; files and units of a subprogram by name.
 * code: own, or for a start procedure that was merged into the binder's "main" this. places: [{ file, first, last }] as in declarations, place: the one of the body if there is one. */
export async function measure(elf, w, prog, room = 0) {
  const units = [...new Set(Object.values(prog.docs).map(d => docInfo(d).name))], list = declarations(w, prog), { subprograms: all, declared, files, start } = (await aside('costs').exchange('analyse', { declared: list, units, room }, elf)).value
  for (const s of all) { s.files = s.files.map(i => files[i]); s.units = s.units.map(i => units[i]) }
  const main = all.find(s => s.name === 'main'), of = new Map(declared.map((d, i) => {
    const { key, places } = list[i], own = d.own.map(k => all[k]), into = d.into.map(k => all[k]), merged = !own.length && into.includes(main) && !/[.]/.test(key.split(' (')[0]) && !all.some(s => s.name === '_ada_' + key.split(' (')[0])
    return [key, { ...d, own, into, code: merged ? [main] : own, places, place: places.find(p => prog.docs[short(p.file)]?.endsWith('#body')) || places[0] }]
  }))
  return { of, all, start }
}
