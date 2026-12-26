// SPDX-License-Identifier: AGPL-3.0-or-later
// The style of the comments in ada/: above what they describe.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'

const root = new URL('../ada/', import.meta.url)
const sources = fs.readdirSync(root, { recursive: true }).filter(f => /\.ad[sb]$/.test(f))
const comment = l => /^\s*--/.test(l)
// Lines that a comment may follow directly, because it describes what comes after it
const opens = l => /(\b(is|private|begin|record|then|else|loop|declare|do|generic|select|exception)|=>|\()\s*(--.*)?$/i.test(l)
const closes = l => /^\s*(\)|(end|private|begin|else|elsif|exception|or)\b)/i.test(l)

function below(text) {
  const lines = text.split('\n'), found = []
  for (let i = 1, j; i < lines.length; i = j + 1) {
    for (j = i; j < lines.length && comment(lines[j]);) j++
    if (j > i && lines[i - 1].trim() && !opens(lines[i - 1]) && (!lines[j]?.trim() || closes(lines[j]))) found.push(i + 1)
  }
  return found
}
test('comments stand above what they describe', () => {
  assert.ok(sources.length > 50); assert.deepEqual(below('   A : Integer;\n   --  about A\n\n   --  about B\n   B : Integer;\n'), [2])
  assert.deepEqual(sources.flatMap(f => below(fs.readFileSync(new URL(f, root), 'utf8')).map(n => `ada/${f}:${n}`)), [])
})
