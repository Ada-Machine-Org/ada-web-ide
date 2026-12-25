// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import { load } from '../src/core/ada.js'

test('values and bytes pass between JavaScript and Ada unchanged', async () => {
  const m = await load('selftest'), all = [null, true, false, 0, -1, 2147483647, 1e15, 0.1, -2.5e-7, 1e300, '', 'a"b\\c\n\t\u0001\u007f', 'ä ≤ → 😀', [], {}, [[], [1, [2]]], { b: 1, a: { 'x y': [null] }, '': 0 }]
  for (const v of [...all, all]) assert.deepEqual(m.call('echo', v), v)
  assert.deepEqual(Object.keys(m.call('echo', { z: 1, a: 2 })), ['z', 'a']); assert.equal(m.call('echo', '\ud800'), '\ufffd')
  const data = Uint8Array.from({ length: 300000 }, (_, i) => i * 7), r = m.exchange('echo', null, data); assert.deepEqual(r.data, data.slice().reverse()); assert.equal(m.exchange('echo', 1).data.length, 0)
  for (let i = 0; i < 300; i++) m.exchange('echo', 'x'.repeat(100000), data); assert.ok(m.x.memory.buffer.byteLength < 20e6, 'memory is given back')
})
test('an exception in Ada is an error in JavaScript, and the module goes on', async () => {
  const m = await load('selftest'); assert.throws(() => m.call('nothing'), e => e.name === 'CONSTRAINT_ERROR' && e.message === 'no call nothing')
  assert.throws(() => m.call('sum', [1, 'x']), /expected NUMBER_KIND, found STRING_KIND/); assert.throws(() => m.call('sum', [2147483647, 1]), e => e.name === 'CONSTRAINT_ERROR', 'overflow is found')
  assert.throws(() => m.call('echo', JSON.parse('['.repeat(300) + ']'.repeat(300))), /nested too deeply/); assert.deepEqual(m.call('sum', [1, 2, 3]), { sum: 6 })
  await assert.rejects(load('missing')); await assert.rejects(load('missing'))
})
