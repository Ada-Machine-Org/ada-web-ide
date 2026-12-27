// SPDX-License-Identifier: AGPL-3.0-or-later
// What each subprogram of the project costs on one target. The figures come from the linked program, by the Ada module "costs" in a worker;
// where the project declares subprograms comes from the module "language". This finds the answer again for a name in the source.
import { aside } from '../core/aside.js'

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
 * -> { of: Map of key -> { own: [subprogram], inlined, into: [subprogram], task }, all: [subprogram], start } */
export async function measure(elf, w, prog, room = 0) {
  const list = declarations(w, prog), { subprograms: all, declared, start } = (await aside('costs').exchange('analyse', { declared: list, room }, elf)).value
  const of = new Map(declared.map((d, i) => [list[i].key, { ...d, own: d.own.map(k => all[k]), into: d.into.map(k => all[k]) }]))
  return { of, all, start }
}
