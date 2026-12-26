// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import { write, UploadError } from '../src/device/pico.js'
import { FakePico } from './fake-pico.js'
const image = n => Uint8Array.from({ length: n }, (_, i) => (i * 31 + (i >> 8)) & 255)

test('an image is erased, written, compared and started', async () => {
  for (const n of [1, 256, 1680, 4096, 9001]) {
    const d = new FakePico(), img = image(n), steps = []; await write(d, img, (s, p) => steps.push([s, p]))
    assert.deepEqual(d.flash.slice(0, n), img); const pages = Math.ceil(n / 256) * 256, sectors = Math.ceil(n / 4096) * 4096; assert.ok(d.flash.slice(n, sectors).every(x => x === 0xff)); assert.ok(d.flash.slice(sectors, sectors + 5000).every(x => x === 0x5a), 'the rest of the flash is untouched')
    assert.deepEqual(d.rebooted, [0, 0x20042000, 500]); assert.equal(d.opened, false); assert.deepEqual([...new Set(steps.map(s => s[0]))], ['Connect', 'Erase', 'Write', 'Compare', 'Start']); assert.ok(steps.every((s, i) => !i || s[1] >= steps[i - 1][1])); assert.equal(d.log.filter(c => c[0] === 5).reduce((s, c) => s + c[2], 0), pages)
  }
})
test('an upload that is broken off leaves no start sector behind, and the next one works', async () => {
  const img = image(20000), full = new FakePico(); await write(full, img)
  for (let k = 2; k < full.log.length; k++) {
    const d = new FakePico({ unplugAt: k }), p = write(d, img); if (k === full.log.length - 1) { await p; continue }          // gone while it restarts: that is what it should do
    await assert.rejects(p, e => e instanceof UploadError && /disconnected[^]*BOOTSEL/.test(e.message)); if (d.log.some(c => c[0] === 3) && !d.log.some(c => c[0] === 5 && c[1] === 0x10000000)) assert.ok(d.flash.slice(0, 256).every(x => x === 0xff))
  }
  const small = image(5000), one = new FakePico(); await write(one, small)
  await Promise.all(Array.from({ length: one.count }, async (_, k) => {                                     // stopped at any transfer, then again without unplugging
    const d = new FakePico({ hangAt: k }); let why; await write(d, small, undefined, { patience: 40 }).catch(e => { assert.ok(e instanceof UploadError); why = e.title }); d.trouble = {}
    if (why === 'The upload stopped') assert.ok(d.flash.slice(0, 4096).every((x, i, a) => x === a[0]) && [0xff, 0x5a].includes(d.flash[0]), `stopped at ${k}: the first sector is erased, or was not touched yet`)
    if (!d.rebooted) { const t = Date.now(); await write(d, small); assert.ok(Date.now() - t < 1000, 'without waiting for the old one') } assert.deepEqual(d.flash.slice(0, 5000), small)
  }))
})
test('what goes wrong is said in plain words', async () => {
  const fails = (t, re, o) => { const d = new FakePico(t); return assert.rejects(write(d, image(9000), undefined, o), e => e instanceof UploadError && (re.test(`${e.title}: ${e.message}`) || assert.fail(`${e.title}: ${e.message}`))).then(() => d) }
  await fails({ deny: true }, /^No access to the Pico: .*UF2/); await fails({ silent: true }, /^The upload stopped: .*does not answer/, { patience: 30 })
  for (const at of [7, 8000]) { const d = await fails({ flip: at }, /^The program did not arrive intact/); assert.equal(d.rebooted, false); assert.ok(d.flash.slice(0, 256).every(x => x === 0xff), 'a damaged program can never start') }
  const h = new FakePico({ halted: true }); await write(h, image(600)); assert.ok(h.rebooted, 'a halted interface is put in order')
  await assert.rejects(write(new FakePico(), new Uint8Array(2 * 1024 * 1024 + 1)), e => /too large/.test(e.title))
})
test('what stopped the upload is said, even if the Pico cannot be opened again to erase the first sector', async () => {
  for (let k = 6; k < 12; k++) {                                                                           // the transfers of WRITE and READ
    const d = new FakePico({ hangAt: k }), open = d.open.bind(d); d.open = async () => { d.trouble.deny = d.count > 0; return open() }
    await assert.rejects(write(d, image(600), undefined, { patience: 40 }), e => e.title === 'The upload stopped' && /At "(Write|Compare)"/.test(e.message), `stopped at ${k}`)
  }
})
test('the reason comes from the Pico', async () => {
  const d = new FakePico(), out = d.transferOut.bind(d); d.transferOut = (n, x) => { if (x.byteLength === 32 && new DataView(x).getUint8(8) === 5) new DataView(x).setUint8(9, 4); return out(n, x) }
  await assert.rejects(write(d, image(600)), e => e.title === 'The upload stopped' && /At "Write": wrong command length/.test(e.message))
  const c = new FakePico(), send = c.transferOut.bind(c); c.transferOut = (n, x) => { if (x.byteLength === 32 && new DataView(x).getUint8(8) === 0x84) new DataView(x).setUint8(9, 4); return send(n, x) }
  await assert.rejects(write(c, image(600)), e => e.title === 'The upload stopped' && /At "Compare": wrong command length/.test(e.message)); assert.ok(c.flash.slice(0, 4096).every(x => x === 255), 'what was not compared is erased')
})
