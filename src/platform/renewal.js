// SPDX-License-Identifier: AGPL-3.0-or-later
// Boards of the samples as earlier versions of the IDE had them, which the runtimes of today refuse. Where nobody has changed them, the present text takes their place.
import { docInfo } from './project.js'

/** A number for a text (cyrb53) that stays the same however the text is laid out, and whether or not it names its version of Ada */
export function print(text) {
  let a = 0xdeadbeef, b = 0x41c6ce57
  for (const c of text.replace(/^\s*pragma Ada_\d+;/, '').replace(/[\s-]/g, '')) { const n = c.codePointAt(0); a = Math.imul(a ^ n, 2654435761); b = Math.imul(b ^ n, 1597334677) }
  a = Math.imul(a ^ a >>> 16, 2246822507) ^ Math.imul(b ^ b >>> 13, 3266489909); b = Math.imul(b ^ b >>> 16, 2246822507) ^ Math.imul(a ^ a >>> 13, 3266489909)
  return (4294967296 * (2097151 & b) + (a >>> 0)).toString(36)
}
/** Climate_Station until 2026-12-30: the Uno used System.GCC_Builtins, and the ESP32-C3 the runtime with tasks, which it always had. */
export const OUTDATED = { 'board@uno#body': '242xvf6tvqu', 'board@esp32c3#spec': '301ye0fs5m', 'board@esp32c3#body': '12r3nhl3tc4' }

/** docs: Map of id -> text, sample: the same for the sample of today. -> { docs, boards: the targets with a new Board } */
export function renewed(docs, sample) {
  const old = id => OUTDATED[id] && print(docs[id]) === OUTDATED[id], boards = []
  for (const board of new Set(Object.keys(OUTDATED).map(id => docInfo(id).board))) {
    const all = l => Object.keys(l).filter(id => docInfo(id).board === board), mine = all(docs)
    // All of a Board or nothing: its parts have to fit together.
    if (mine.some(old) && mine.every(id => old(id) || sample[id] !== undefined && print(docs[id]) === print(sample[id]))) { boards.push(board); docs = { ...docs, ...Object.fromEntries(all(sample).map(id => [id, sample[id]])) } }
  }
  return { docs, boards }
}
