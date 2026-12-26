// SPDX-License-Identifier: AGPL-3.0-or-later
// The Ada modules esp and devices do with random answers of boards what they did before their proof: see test/random-boards.mjs.
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { load } from '../src/core/ada.js'
import { REFERENCE, ROUNDS, transcript } from './random-boards.mjs'

const expected = JSON.parse(fs.readFileSync(REFERENCE, 'utf8'))
for (const [kind, n] of Object.entries(ROUNDS)) test(`random answers, ${kind}: every step and every byte is as recorded`, async () => assert.equal(await transcript(load, kind, 1, n), expected[kind]))
