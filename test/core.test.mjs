// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import fs from 'node:fs'
import { Breakdown, load, onBreakdown } from '../src/core/ada.js'
import { decode, encode } from '../src/core/cbor.js'

test('values and bytes pass between JavaScript and Ada unchanged', async () => {
  const m = await load('selftest'), all = [null, true, false, 0, -1, 2147483647, 1e15, 0.1, -2.5e-7, 1e300, 0.1 + 0.2, -1 / 3, 123456789.12345679, 2 ** 53, 1.7976931348623157e308, '', 'a"b\\c\n\t\u0001\u007f', 'ä ≤ → 😀', [], {}, [[], [1, [2]]], { b: 1, a: { 'x y': [null] }, '': 0 }]
  for (const v of [...all, all]) assert.deepEqual(m.call('echo', v), v)
  assert.deepEqual(Object.keys(m.call('echo', { z: 1, a: 2 })), ['z', 'a']); assert.equal(m.call('echo', '\ud800'), '\ufffd')
  for (const [half, read] of [['\ud800\ud800', '\ufffd\ufffd'], ['\ud800\u0001', '\ufffd\u0001'], ['\ud800\\n', '\ufffd\\n'], ['\ud800x', '\ufffdx']]) assert.equal(m.call('echo', half), read)
  const data = Uint8Array.from({ length: 300000 }, (_, i) => i * 7), r = m.exchange('echo', null, data); assert.deepEqual(r.data, data.slice().reverse()); assert.equal(m.exchange('echo', 1).data.length, 0)
  for (let i = 0; i < 300; i++) m.exchange('echo', 'x'.repeat(100000), data); assert.ok(m.x.memory.buffer.byteLength < 20e6, 'memory is given back')
})
const hex = s => Uint8Array.from(s.match(/\w\w/g) || [], x => parseInt(x, 16)), shown = b => [...b].map(x => x.toString(16).padStart(2, '0')).join('')
/** Calls echo with these bytes as its arguments, past the page's own writer; gives the bytes of the answer. */
function raw(m, args) {
  const x = m.x, into = new Uint8Array(x.memory.buffer, x.room(4 + args.length)); into.set(new TextEncoder().encode('echo')); new Uint8Array(x.memory.buffer).set(args, into.byteOffset + 4)
  const failed = x.call(4, args.length, 0), b = new Uint8Array(x.memory.buffer, x.value_at(), x.value_length()).slice(); if (failed) throw new Error(decode(b)); return b
}
test('values pass as CBOR: each has one form, and both sides write the same', async () => {
  const m = await load('selftest')
  // most of them from RFC 8949, appendix A
  for (const [v, want] of [[0, '00'], [23, '17'], [24, '1818'], [255, '18ff'], [256, '190100'], [65535, '19ffff'], [65536, '1a00010000'], [4294967295, '1affffffff'], [4294967296, '1b0000000100000000'], [2 ** 53 - 1, '1b001fffffffffffff'],
    [-1, '20'], [-24, '37'], [-25, '3818'], [-1000, '3903e7'], [1 - 2 ** 53, '3b001ffffffffffffe'], [2 ** 53, 'fb4340000000000000'], [-(2 ** 53), 'fbc340000000000000'], [1.1, 'fb3ff199999999999a'], [-4.1, 'fbc010666666666666'], [0.5, 'fb3fe0000000000000'], [5e-324, 'fb0000000000000001'], [1.7976931348623157e308, 'fb7fefffffffffffff'],
    [2 ** 51 + 0.5, 'fb4320000000000001'], [-0, '00'], [false, 'f4'], [true, 'f5'], [null, 'f6'], [undefined, 'f6'], [NaN, 'f6'], [Infinity, 'f6'], ['', '60'], ['IETF', '6449455446'], ['ü', '62c3bc'], ['水', '63e6b0b4'], ['𐅑', '64f0908591'], ['\ud800', '63efbfbd'],
    [[], '80'], [[1, [2, 3]], '8201820203'], [[undefined, 1], '82f601'], [{}, 'a0'], [{ b: 1, a: undefined, 'é': [] }, 'a2616201' + '62c3a980']]) {
    const b = shown(encode(v)); assert.equal(b, want, String(v)); assert.equal(shown(raw(m, hex(want))), want)
  }
  for (const n of [22, 23, 24, 25, 85, 86, 127, 255, 256, 257, 21845, 21846, 65535, 65536, 65537]) for (const c of ['a', 'ä', '水', '😀', '\ufeff']) for (const v of [c.repeat(n), 'a'.repeat(n - 1) + c]) assert.ok(m.call('echo', v) === v, `${n} times ${c}`)
  for (const n of [23, 24, 255, 256, 65536]) { const l = Array.from({ length: n }, (_, i) => i % 3); assert.deepEqual(m.call('echo', l), l) }
  const o = Object.fromEntries(Array.from({ length: 300 }, (_, i) => [`x${i}`, i])); assert.deepEqual(Object.entries(m.call('echo', o)), Object.entries(o))
  const odd = JSON.parse('{"__proto__":{"a":1},"constructor":2,"toString":null}'), back = m.call('echo', odd); assert.deepEqual(Object.keys(back), Object.keys(odd)); assert.equal(Object.getPrototypeOf(back), Object.prototype)
  for (const v of [1n, () => 1, [Symbol('x')], { f() {} }]) assert.throws(() => m.call('echo', v), TypeError); assert.equal(m.call('echo', 1), 1)
})
test('malformed CBOR is an error on both sides, and the module goes on', async () => {
  const m = await load('selftest'), deep = n => '81'.repeat(n) + 'f6'
  for (const [what, bytes, message] of [
    ['cut off', '18 19ff 1a000000 1b00000000000000 fb00 61 62 63e6b0 81 8201 a1 a16161 9a00100000 bb0000000100000000 7a7fffffff', /data ends early at \d+$/],
    ['a longer form than needed', '1817 190018 1900ff 1a0000ffff 1b00000000ffffffff 3817 780161 980101 b8016161f6 9b00000000000000ff', /shortest form at 0$/],
    ['too large', '1b0020000000000000 1bffffffffffffffff 3b001fffffffffffff 3bffffffffffffffff', /integer too large at 0$/],
    ['no double of ours', 'fb7ff0000000000000 fbfff0000000000000 fb7ff8000000000000 fb7ff0000000000001 fb0000000000000000 fb8000000000000000 fb3ff0000000000000 fb433fffffffffffff', /not finite, or an integer sent as a double at 0$/],
    ['other kinds', '40 4101 c074 d9d9f7f6 f7 e0 f820 f93c00 fa3f800000 ff 1c 1f 3f 5f 7f61 9f01ff bf616101ff fc', /unexpected kind of data at 0$/],
    ['text that is not UTF-8', '6180 61c3 62c328 62c080 62c1bf 63e08080 63eda080 63edbfbf 64f0808080 64f4908080 64f5808080 63e28228 61ff 6361c361', /text that is not UTF-8 at 0$/],
    ['names', 'a101f6 a1f6f6 a180f6', /a name that is no text at 1$/], ['a name twice', 'a2616101616102', /a name for the second time at 4$/],
    ['more than one value', 'f6f6 0000 8000 a000 616161', /data after the value at \d$/], ['nested', deep(201) + ' ' + deep(100000), /nested too deeply at 201$/],
  ]) for (const x of bytes.split(' ')) assert.throws(() => raw(m, hex(x)), message, `${what}: ${x.slice(0, 40)}`)
  assert.equal(shown(raw(m, hex(deep(200)))), deep(200)); assert.throws(() => raw(m, hex('')), /does not fit its room/)
  // whatever arrives: an error or a value, which is then sent back in the same form
  let seed = 1, fine = 0; const next = n => (seed = Math.imul(seed, 48271) >>> 0) % 65521 % n, some = [encode({ a: [1, -300, 0.1, 'ä😀', { b: null, c: true }], long: 'x'.repeat(40), n: 1e12 }).slice(), hex('8300f56161')]
  for (let i = 0; i < 20000; i++) {
    let b = i % 4 ? some[next(2)].slice() : Uint8Array.from({ length: next(12) }, () => next(256)); if (i % 4) for (let k = 1 + next(3); k > 0; k--) b[next(b.length)] = next(256); if (i % 4 === 3) b = b.slice(0, next(b.length + 1))
    let r; try { r = raw(m, b) } catch (e) { assert.match(e.message, /^(JSON\.FORMAT_ERROR|CONSTRAINT_ERROR): [a-z].* (at \d+|its room)$/); continue }
    fine++; assert.equal(shown(r), shown(b)); assert.equal(encode(decode(b)).length, b.length)      // JavaScript puts names like "6" first
  }
  assert.ok(fine > 1000, `${fine} were values`)
  for (const x of ['', '18', '62', '6261', '8101f6', '81', '9affffffff', 'bbffffffffffffffff', 'a1', 'a101f6', '1c', '9f', '40', 'f7', 'c0', 'f6f6', 'fb00']) assert.throws(() => decode(hex(x)), x || 'nothing')
  assert.throws(() => m.call('nested', 201), /nested too deeply/); for (const n of [2, -2]) assert.throws(() => m.call('infinite', n), /not finite|invalid data/); assert.equal(m.call('infinite', 1), Number.MAX_VALUE)
  assert.deepEqual(m.call('sum', [1, 2]), { sum: 3 })
})
test('objects with many or long names', async () => {
  const m = await load('selftest'), name = k => encode(String(k)).slice(), map = keys => { const b = [0xb9, keys.length >> 8, keys.length & 255]; for (const k of keys) b.push(...name(k), 0xf6); return keys.length < 24 ? [0xa0 | keys.length, ...b.slice(3)] : keys.length < 256 ? [0xb8, ...b.slice(2)] : b }
  // a name that comes twice is found wherever the two are, and nothing else is taken for one
  let seed = 7, twice = 0; const next = n => (seed = Math.imul(seed, 48271) >>> 0) % 65521 % n
  for (let i = 0; i < 1500; i++) {
    const keys = Array.from({ length: 28 + next(40) }, () => next(i % 2 ? 600 : 60000)), b = Uint8Array.from(map(keys))
    if (new Set(keys).size === keys.length) assert.equal(shown(raw(m, b)), shown(b)); else { twice++; assert.throws(() => raw(m, b), /a name for the second time/, String(keys)) }
  }
  assert.ok(twice > 300 && twice < 1200, `${twice} with a name twice`)
  for (const [i, j] of [[0, 1], [0, 299], [298, 299], [150, 151]]) { const keys = Array.from({ length: 300 }, (_, k) => k); keys[j] = keys[i]; const at = 4 + keys.slice(0, j).reduce((n, k) => n + name(k).length + 1, 0); assert.throws(() => raw(m, Uint8Array.from([0x81, ...map(keys)])), new RegExp(`a name for the second time at ${at}$`)) }
  // eight times as many names may take 8 times as long and a little more, not 64 times: such a value can come from another person's browser
  const time = n => { const o = Object.fromEntries(Array.from({ length: n }, (_, i) => [`k${i}`, 0])); return Math.min(...[1, 2, 3].map(() => { const t = performance.now(); m.call('same', [o, null]); return performance.now() - t })) }
  time(5000); const few = time(5000), many = time(40000); assert.ok(many < 32 * few, `${few} ms for 5,000 names, ${many} ms for 40,000`)
  const long = 'x'.repeat(3e6); assert.deepEqual(m.call('echo', { [long]: 1 }), { [long]: 1 }); assert.deepEqual(m.call('sum', [1]), { sum: 1 })
})
test('JSON files with many names in an object', async () => {
  const m = await load('selftest'), names = n => Array.from({ length: n }, (_, i) => `n${Math.imul(i + 1, 48271) >>> 0}`)
  // in the order of the file, whatever the names look like; of a name that comes twice the last value counts, at the first place
  for (const list of [names(200), names(200).sort(), names(200).sort().reverse(), names(33), names(32), names(31)]) {
    const text = `{${list.map((k, i) => `"${k}":${i}`)},"${list[7]}":"last","${list.at(-1)}":[]}`, v = m.call('read', text)
    assert.equal(JSON.stringify(v), JSON.stringify(JSON.parse(text))); assert.equal(m.call('same', [v, { ...v }]), true); assert.equal(m.call('same', [v, { ...v, [list[20]]: -1 }]), false)
  }
  // As above: a lock of another project may have that many. Eight times as many may not take 64 times as long.
  const time = n => { const t = JSON.stringify(Object.fromEntries(names(n).map(k => [k, 0]))); return Math.min(...[1, 2, 3].map(() => { const s = performance.now(); m.call('read', t); return performance.now() - s })) }
  time(2500); const few = time(2500), many = time(20000); assert.ok(many < 32 * few, `${few} ms for 2,500 names, ${many} ms for 20,000`)
})
test('a module that breaks down: one without a memory goes on, the others ask for a reload', async () => {
  const told = []; onBreakdown(e => told.push(e)); const warn = console.warn; console.warn = () => {}
  try {
    const m = await load('selftest'), x = m.x, trap = () => { m.x = { ...x, memory: x.memory, call() { throw new WebAssembly.RuntimeError('memory access out of bounds') } } }
    trap(); assert.throws(() => m.call('sum', [1]), e => e instanceof Breakdown && e.again && /\(selftest\) broke down\. It was started anew/.test(e.message) && /out of bounds/.test(e.cause.message))
    assert.notEqual(m.x, x); assert.deepEqual(m.call('sum', [1, 2]), { sum: 3 }, 'a new instance answers'); assert.equal(told.length, 1)
    assert.throws(() => m.call('nothing'), e => !(e instanceof Breakdown)); assert.equal(told.length, 1, 'an error of the Ada code is none')
    // alire keeps the catalogue
    const a = await load('alire'), was = a.x; a.x = { ...was, memory: was.memory, call() { throw new WebAssembly.RuntimeError('unreachable') } }
    try { for (let i = 0; i < 2; i++) assert.throws(() => a.call('open', {}), e => e instanceof Breakdown && !e.again && /Load the page again/.test(e.message)); assert.equal(told.length, 2, 'told once') } finally { a.x = was; a.broken = null }
  } finally { console.warn = warn; onBreakdown(() => {}) }
})
test('JSON text is read and written for files, and values are compared', async () => {
  const m = await load('selftest'), all = [null, true, 0, -1, 1e15, 0.1, -2.5e-7, 1e300, 0.1 + 0.2, -1 / 3, 123456789.12345679, 2 ** 53, 1.7976931348623157e308, 'a"b\\c\n\t\u0001\u007f', 'ä ≤ → 😀', [[], [1, [2]]], { b: 1, a: { 'x y': [null] }, '': 0 }]
  for (const v of [...all, all]) { assert.deepEqual(m.call('read', JSON.stringify(v, null, 2)), v); assert.deepEqual(JSON.parse(m.call('write', v)), v); assert.equal(m.call('same', [v, v]), true) }
  assert.equal(m.call('write', { a: [1, 'x\n', null, false] }), '{"a":[1,"x\\n",null,false]}'); assert.deepEqual(m.call('read', '{"a":1,"a":2}'), { a: 2 })
  for (const [t, v] of [['"\\ud83d\\ude00\\/"', '😀/'], ['"\\ud800"', '\ufffd'], ['"\\ud800\\ud800x"', '\ufffd\ufffdx'], ['"\\ud800\\n"', '\ufffd\n']]) assert.equal(m.call('read', t), v)
  for (const t of ['', '{', '[1,]', '{"a"}', '"a', '"\n"', '"\\x"', '"\\u12"', 'nul', '1 2', '-', '1e999']) assert.throws(() => m.call('read', t), e => e.name === 'JSON.FORMAT_ERROR', t)
  assert.throws(() => m.call('read', '['.repeat(300) + ']'.repeat(300)), /nested too deeply/)
  for (const [i, v] of all.entries()) for (const [k, w] of all.entries()) assert.equal(m.call('same', [v, w]), i === k)
  for (const [a, b] of [[[1], [1, 2]], [{ a: 1, b: 2 }, { b: 2, a: 1 }], [{ a: 1 }, { b: 1 }], [[], {}]]) assert.equal(m.call('same', [a, b]), false)
})
test('only modules that read files as JSON carry the reader for it', () => {
  const dir = new URL('../wasm/', import.meta.url), has = f => fs.readFileSync(new URL(f, dir)).includes('string without end')
  assert.deepEqual(fs.readdirSync(dir).filter(has).sort(), ['delivery.wasm', 'selftest.wasm', 'storage.wasm'])
})
test('an exception in Ada is an error in JavaScript, and the module goes on', async () => {
  const m = await load('selftest'); assert.throws(() => m.call('nothing'), e => e.name === 'CONSTRAINT_ERROR' && e.message === 'no call nothing')
  assert.throws(() => m.call('sum', [1, 'x']), /expected NUMBER_KIND, found STRING_KIND/); assert.throws(() => m.call('sum', [2147483647, 1]), e => e.name === 'CONSTRAINT_ERROR', 'overflow is found')
  assert.deepEqual(m.call('sum', [-2147483648]), { sum: -2147483648 }); for (const n of [-2147483649, 2147483648, 0.5]) assert.throws(() => m.call('sum', [n]), /expected an integer/)
  m.x.room(4); assert.equal(m.x.call(1000, 1, 0), 1, 'more than there was room for'); assert.equal(m.x.call(2147483647, 2147483647, 2147483647), 1); assert.equal(m.x.call(-1, 1, 0), 1)
  assert.throws(() => m.call('echo', JSON.parse('['.repeat(300) + ']'.repeat(300))), /nested too deeply/); assert.deepEqual(m.call('sum', [1, 2, 3]), { sum: 6 })
  await assert.rejects(load('missing')); await assert.rejects(load('missing'))
})
