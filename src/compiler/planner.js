// SPDX-License-Identifier: AGPL-3.0-or-later
// The Ada module "build" (ada/build/build.ads): the build plan and all that is decided about it.
import { load } from '../core/ada.js'

export const planner = await load('build')
const enc = new TextEncoder()
/** A call with files, { name: text or bytes }: their names and sizes go along as `texts`, the texts as bytes. -> { value, data } */
export function withTexts(call, args, files) {
  const l = Object.entries(files).map(([f, s]) => [f, typeof s === 'string' ? enc.encode(s) : s]), all = new Uint8Array(l.reduce((n, [, b]) => n + b.length, 0))
  let at = 0; for (const [, b] of l) { all.set(b, at); at += b.length }
  return planner.exchange(call, { ...args, texts: l.map(([f, b]) => [f, b.length]) }, all)
}
