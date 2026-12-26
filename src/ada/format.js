// SPDX-License-Identifier: AGPL-3.0-or-later
// Width-driven Ada formatter, written in Ada (ada/language/layout.ads).
//
// It never changes what the program says: it only decides the white
// space between tokens, keyword case, and where a comment paragraph wraps.
// Its result is a list of small edits rather than a new text, so cursor,
// selection, bookmarks and undo history survive every reflow.
import { ask } from './syntax.js'

export const CANONICAL_WIDTH = 79

/**
 * Edits that lay `src` out for `width` columns: [{ from, to, insert }].
 * Returns null while the source has syntax errors.
 * `keep` is an optional position whose surrounding white space is left alone.
 */
export function formatEdits(src, width = CANONICAL_WIDTH, keep = -1) {
  const { value, ints } = ask('format', src, [Math.floor(width), keep]); if (value === null) return null
  const edits = []; let at = 0
  for (let i = 0; i < ints.length; i += 3) edits.push({ from: ints[i], to: ints[i + 1], insert: value.slice(at, at += ints[i + 2]) })
  return edits
}
export function applyEdits(src, edits) {
  let out = '', at = 0
  for (const e of edits) { out += src.slice(at, e.from) + e.insert; at = e.to }
  return out + src.slice(at)
}
export function format(src, width = CANONICAL_WIDTH) {
  const e = formatEdits(src, width)
  return e ? applyEdits(src, e) : src
}
