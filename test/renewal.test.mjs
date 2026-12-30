// SPDX-License-Identifier: AGPL-3.0-or-later
import { test } from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { format } from '../src/ada/format.js'
import { renewed, print, OUTDATED } from '../src/platform/renewal.js'

const read = f => fs.readFileSync(new URL(f, import.meta.url), 'utf8'), UNO = 'board@uno#body'
const now = Object.fromEntries(['uno', 'esp32c3'].flatMap(b => [['ads', 'spec'], ['adb', 'body']].map(([x, part]) => [`board@${b}#${part}`, read(`../data/projects/climate_station/boards/${b}/board.${x}`)])))
const uno = read('reference/climate-uno-board-2026-12-29.adb'), rest = { 'main#body': 'procedure Main is null;' }

test('a Board of the old sample is renewed, however it is laid out', () => {
  assert.equal(print(uno), OUTDATED[UNO])
  for (const w of [40, 79, 120]) assert.deepEqual(renewed({ ...now, ...rest, [UNO]: format(uno, w) }, now), { docs: { ...now, ...rest }, boards: ['uno'] })
})
test('what is up to date, edited or not of the sample stays', () => {
  const stays = docs => assert.deepEqual(renewed(docs, now), { docs, boards: [] })
  stays({ ...now, ...rest }); stays(rest); stays({ ...rest, [UNO]: uno.replace('SPARK_Mode', 'SPARK_Mode => Off') })
  stays({ ...now, [UNO]: uno, 'board@uno#spec': now['board@uno#spec'].replace('end Board;', '   X : Integer;\nend Board;') })
})
test('a Board stored before the texts named their version of Ada counts as today\'s', () => {
  const bare = Object.fromEntries(Object.entries(now).map(([id, t]) => [id, t.replace(/^pragma Ada_\d+;\n\n/, '')])); assert.notDeepEqual(bare, now)
  assert.deepEqual(renewed({ ...bare, [UNO]: uno }, now).docs, { ...bare, 'board@uno#spec': now['board@uno#spec'], [UNO]: now[UNO] })
})
test('no Board of today counts as outdated', () => { for (const [id, x] of Object.entries(OUTDATED)) assert.notEqual(print(now[id]), x) })
