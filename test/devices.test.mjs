// SPDX-License-Identifier: AGPL-3.0-or-later
import test from 'node:test'
import assert from 'node:assert/strict'
import { load } from '../src/core/ada.js'
import { write as writeUno } from '../src/device/uno.js'
import { UploadError } from '../src/device/pico.js'
import { Line, maker } from '../src/device/serial.js'
import { Monitor, events, baudOf } from '../src/device/monitor.js'
import { FakePort, FakeUno, event } from './fake-uno.js'
import { Boards } from '../src/ui/boards.js'
import { project, analyse, library } from './helpers.mjs'

const write = (port, img, progress) => writeUno(port, img, progress, { pace: 0.1 })
const image = n => Uint8Array.from({ length: n }, (_, i) => (i * 31 + (i >> 8)) & 255), wait = ms => new Promise(r => setTimeout(r, ms))
const free = p => { assert.equal(p.isOpen, false, 'the port is given back'); return p }
const fails = async (t, re, n = 600) => { const u = new FakeUno(t); await assert.rejects(write(u, image(n)), e => e instanceof UploadError && (re.test(`${e.title}: ${e.message}`) || assert.fail(`${e.title}: ${e.message}`))); return free(u) }

test('an Uno is reset, written, compared and started', async () => {
  for (const n of [1, 128, 600, 4480]) {
    const u = new FakeUno(), steps = []; await write(u, image(n), (s, at) => steps.push([s, at])); free(u)
    assert.deepEqual(u.flash.slice(0, n), image(n)); assert.ok(u.flash.slice(Math.ceil(n / 128) * 128).every(x => x === 255), 'nothing else is written'); assert.equal(u.runs, 1); assert.deepEqual(u.opens, [115200])
    assert.deepEqual([...new Set(steps.map(s => s[0]))], ['Connect', 'Write', 'Compare', 'Start']); assert.ok(steps.every((s, i) => !i || s[1] >= steps[i - 1][1])); assert.equal(steps.at(-1)[1], 1)
  }
})
test('an Uno with the older bootloader is written at 57600 baud, and its smaller room is respected', async () => {
  const u = new FakeUno({ old: true }); await write(u, image(600)); free(u); assert.deepEqual(u.opens, [115200, 57600]); assert.deepEqual(u.flash.slice(0, 600), image(600))
  const v = await fails({ old: true }, /too large: .*older bootloader.*30720.*30848/, 30721); assert.ok(!v.log.includes('d'))
  const w = await fails({}, /too large: .*32384.*32256/, 32257); assert.equal(w.opens.length, 0)
})
test('what goes wrong with an Uno is said in plain words, and a program that arrived in part cannot run', async () => {
  const other = await fails({ chip: [0x1e, 0x98, 0x01] }, /^This is not an Uno: .*1E 98 01.*Nothing was written/); assert.ok(!other.log.includes('d'))
  await fails({ busy: 9 }, /^The port could not be opened: .*Another program/); const dead = await fails({ dead: true }, /^The Uno does not answer: .*port of the Uno/); assert.deepEqual(dead.opens, [115200, 57600, 115200, 57600, 115200, 57600])
  for (const at of [3, 300]) { const u = await fails({ flip: at }, /^The program did not arrive intact/); assert.equal(u.runs, 0); assert.ok(at === 3 || u.flash.slice(0, 128).every((x, i) => x === (i % 2 ? 0xcf : 0xff)), 'the first page only jumps to itself'); if (at === 3) assert.equal(u.log.slice(-2).join(''), 'Ud', 'and is put back if it is damaged itself') }
  const gone = await fails({ unplugAt: 8 }, /^The connection broke off: .*plug the board in again/); assert.equal(gone.flash[1], 0xcf)
  const mute = await fails({ stopAt: 8 }, /^The upload stopped: .*no longer answers.*does nothing until an upload succeeds/); assert.equal(mute.flash[1], 0xcf)
  const good = new FakeUno(); await write(good, image(600)); const last = c => good.log.lastIndexOf(c)
  for (const at of [last('d'), last('t')]) { const u = await fails({ stopAt: at }, /^The upload stopped: .*no longer answers.*may be on it already, but it has not passed the comparison\.$/); if (at === last('t')) assert.deepEqual(u.flash.slice(0, 600), image(600), 'the whole program is there') }
})
test('a command that gets lost only costs another reset', async () => { for (const at of [1, 3, 9, 15]) { const u = new FakeUno({ dropOnce: at }); await write(u, image(600)); free(u); assert.deepEqual(u.flash.slice(0, 600), image(600)); assert.equal(u.log.at(-1), 'Q') } })
test('a line is closed cleanly, and noise does not end it', async () => {
  const p = new FakePort(), l = new Line(p); await l.open(9600); p.say(1, 2); p.say(3); await wait(5); assert.deepEqual([...await l.wait(50)], [1, 2, 3]); assert.equal(await l.wait(10), null)
  p.noise(); await wait(5); p.say(4); assert.deepEqual([...await l.wait(50)], [4]); assert.equal(l.noise, 1); await l.close(); await l.close(); assert.equal(p.isOpen, false)
  await l.open(115200); p.unplug(); await assert.rejects(l.wait(50), e => e instanceof UploadError && /device has been lost/.test(e.message)); await l.close(); assert.equal(maker(new FakePort({ vendor: 0x1a86 })), 'CH340'); assert.equal(maker(new FakePort({ vendor: 1 })), null)
})

const known = [0x1000, 0x1002], decoder = async (o = {}) => { const m = await load('devices'), id = m.call('monitor.start', { known, crates: ['bme280'], ...o }); return (b, quiet = 1) => { const r = m.exchange('monitor.feed', { id, quiet }, b ? Uint8Array.from(b) : undefined).value; return r.rows.map(x => x.kind === 'event' ? [x.level, x.name ?? x.event, x.value] : [x.kind, x.text]) } }
test('the monitor finds the events of Machine.Blocking.Log_Sink in the bytes', async () => {
  let f = await decoder(); assert.deepEqual(f([...event(0x1000, 2508), ...event(0x1000, -523), ...event(0x1002, 0, 0), ...event(0x7fff, 1, 4)]), [['Info', 0x1000, 2508], ['Info', 0x1000, -523], ['Error', 0x1002, 0], ['Trace', 0x7fff, 1]])
  assert.deepEqual(event(0x1000, 7).flatMap(b => f([b])), [['Info', 0x1000, 7]], 'byte by byte'); assert.deepEqual(f(event(1, 0x58, 1)), [['Warning', 'BME280.Ev_Wrong_Id', 0x58]])
  for (let cut = 1; cut < 7; cut++) for (const gap of [0, 500]) {                                             // connected while an event is on its way
    f = await decoder(); const all = [...event(0x1000, 2508).slice(cut), ...event(0x1000, 2509), ...event(0x1002)], a = 7 - cut, r = gap ? [...f(all.slice(0, a)), ...f(all.slice(a, a + 7), gap), ...f(all.slice(a + 7), gap)] : f(all)
    assert.deepEqual(r.slice(-2), [['Info', 0x1000, 2509], ['Info', 0x1002, 0]], `from byte ${cut}, pause ${gap}`); assert.ok(r.slice(0, -2).every(x => x[0] === 'bytes'), JSON.stringify(r))
  }
  for (let cut = 1; cut < 7; cut++) for (const size of [1, 2, 3, 7, 99]) {                                    // the same in pieces of any size
    f = await decoder({ known: [0x1000] }); const all = Array(6).fill(event(0x1000, 2508)).flat().slice(cut), r = []; for (let i = 0; i < all.length; i += size) r.push(...f(all.slice(i, i + size)))
    assert.deepEqual(r.filter(x => x[0] !== 'bytes'), Array(5).fill(['Info', 0x1000, 2508]), `from byte ${cut}, ${size} at a time`)
  }
  f = await decoder(); assert.deepEqual([...f(event(0x7fff, 1)), ...f(null, 60)], [['Info', 0x7fff, 1]], 'a first event that is not declared')
  f = await decoder(); assert.deepEqual([...f([1, ...event(0x1000, 1)]), ...f(null, 60)], [['bytes', '01'], ['Info', 0x1000, 1]], 'one byte before a known event, then a pause')
  f = await decoder(); assert.deepEqual([...f([...event(0x7fff, 1), 2]), ...f(null, 60)], [['Info', 0x7fff, 1], ['bytes', '02']], 'a pause one byte after an event that is not declared')
  f = await decoder(); f(event(0x1000)); assert.deepEqual(f(event(0x1000, 5).slice(0, 4)), []); assert.deepEqual(f(event(0x1000, 5).slice(4), 100), [['Info', 0x1000, 5]], 'a page that was busy loses no event'); f(event(0x1000).slice(0, 5)); assert.deepEqual(f(event(0x1002), 500), [['bytes', '02 10 00 00 00'], ['Info', 0x1002, 0]])
})
test('after a lost byte in a stream without pauses, the events are found again', async () => {
  const numbers = [1, 2, 0x1000], all = Array.from({ length: 40 }, (_, i) => [numbers[i % 2], i % 5 ? 1000 + i : 0 - i]), stream = all.flatMap(([e, v]) => event(e, v))
  for (let lost = 35; lost < 42; lost++) for (const size of [1, 7, 16, 300]) {
    const f = await decoder({ known: numbers, crates: [] }), s = stream.toSpliced(lost, 1), rows = []; for (let i = 0; i < s.length; i += size) rows.push(...f(s.slice(i, i + size)))
    assert.deepEqual(rows.slice(0, 5), all.slice(0, 5).map(([e, v]) => ['Info', e, v])); assert.deepEqual(rows.slice(-28), all.slice(-28).map(([e, v]) => ['Info', e, v]), `byte ${lost}, ${size} at a time`); assert.ok(rows.slice(5, -28).some(r => r[0] === 'bytes'), 'the damage can be seen')
  }
})
test('events that the source does not declare are not taken for damage', async () => {
  for (const [level, values] of [[0, [0, 1, 2, 0x10000]], [2, [0, 1, 2, 256, 0x10000]]]) for (const value of values) for (const size of [1, 16, 300]) {
    const f = await decoder({ known: [1, 2], crates: [] }), all = [[1, 5], ...Array(20).fill([9, value]), [2, 1], [9, value]], s = all.flatMap(([e, v]) => event(e, v, level)), rows = []; for (let i = 0; i < s.length; i += size) rows.push(...f(s.slice(i, i + size)))
    assert.deepEqual(rows, all.map(([e, v]) => [level ? 'Info' : 'Error', e, v]), `value ${value}, ${size} at a time`)
  }
})
test('what has ended is no longer there', async () => {
  const m = await load('devices'); for (const [kind, args] of [['monitor', {}], ['stk500', null], ['picoboot', { room: 4096 }]]) { const id = m.call(kind + '.start', args); m.call(kind + '.end', { id }); assert.throws(() => m.call(kind + '.end', { id }), /no session/, kind) }
})
test('text and other bytes are shown as they are', async () => {
  const text = s => [...new TextEncoder().encode(s)]; let f = await decoder()
  assert.deepEqual(f([...event(0x1000, 1), ...text('ADA-MACHINE-TEST: PASS\r\n'), ...event(0x1002)]), [['Info', 0x1000, 1], ['text', 'ADA-MACHINE-TEST: PASS'], ['Info', 0x1002, 0]])
  assert.deepEqual(f(text('21 °C ≤ 30\n\nend')), [['text', '21 °C ≤ 30'], ['text', '']]); assert.deepEqual(f(null, 80), [['text', 'end']]); assert.deepEqual(f([0xff, 0xc3, 10]), [['bytes', 'FF C3 0A']])
  f = await decoder({ mode: 'text' }); assert.deepEqual(f([...text('a\tb\n'), 1, 65, 10]), [['text', 'a\tb'], ['text', '.A']]); f = await decoder({ mode: 'hex' }); assert.deepEqual(f([...Array(17).keys()]), [['bytes', '00 01 02 03 04 05 06 07 08 09 0A 0B 0C 0D 0E 0F']]); assert.deepEqual(f(null, 80), [['bytes', '10']])
  f = await decoder(); let seed = 7; for (let i = 0; i < 2000; i++) f(Array.from({ length: i % 40 }, () => (seed = seed * 1103515245 + 12345 & 0x7fffffff) >> 16 & 255), i % 90)         // whatever comes, it goes on
  f(null, 500); assert.deepEqual(f(event(0x1000, 3)), [['Info', 0x1000, 3]]); assert.equal(f(Array.from({ length: 20000 }, (_, i) => event(0x1000, 9)[i % 7])).length, 2857)
})
test('names, numbers and rates come from the source', () => {
  const a = analyse(project('climate_station'), library), e = events(a, 'uno'); assert.deepEqual([...e].map(([n, l]) => [n, l.map(s => `${s.unit.name}.${s.name}`).join()]), [[0x1000, 'Events.Measured'], [0x1001, 'Events.Sensor_Lost'], [0x1002, 'Events.Alarm_Raised'], [0x1003, 'Events.Alarm_Cleared']])
  assert.equal(baudOf(a, 'uno'), 9600); assert.equal(baudOf(a, 'pico'), 115200); assert.equal(baudOf(analyse(project('blink'), library), 'uno'), null)
})
/** Waits for something to happen, however busy the machine is. */
const until = async f => { for (let i = 0; i < 500 && !f(); i++) await wait(10) }
test('a monitor reads a port, says when it is gone, and gives it back', async () => {
  const p = new FakePort(), rows = []; let over = null; const m = new Monitor(p, { baud: 9600, known, rows: l => rows.push(...l), ended: e => { over = e } }); await m.open(); p.say(event(0x1000, 1)); p.say(65); await until(() => rows.length > 1); assert.deepEqual(rows.map(r => r.kind), ['event', 'text'])
  m.show('hex'); const n = rows.length; p.say(event(0x1000, 1)); await until(() => rows.length > n); assert.equal(rows.at(-1).text, '02 10 00 00 00 00 01'); await m.close(); assert.equal(p.isOpen, false); assert.equal(over, null)
  await m.open(); p.unplug(); await until(() => over); assert.match(over.title, /broke off/); await m.close()
})

/** Boards as in the page, with pretended ports. plug(port): what the browser says when a port is there. */
const boards = () => {
  let plug; Object.defineProperty(globalThis, 'navigator', { configurable: true, value: { userAgent: '', serial: { getPorts: async () => [], addEventListener: (what, f) => { if (what === 'connect') plug = port => f({ target: port }) } } } })
  const p = project('climate_station'), an = analyse(p, library), rows = [], b = new Boards({ project: p, analysis: () => an, stale: false }, { rows: l => rows.push(...l), draw() {} }); return { b, rows, an, plug: async port => { plug(port); await b.turn }, state: tid => b.links.get(tid).state }
}
test('Disconnect while a port is being opened gives it back', async () => {
  const { b, state } = boards(), p = new FakePort(), open = p.open.bind(p); p.open = async o => { await wait(60); return open(o) }
  let r = b.read('uno', p); await wait(30); assert.equal(state('uno'), 'opening'); await b.stop('uno'); await r; assert.equal(state('uno'), 'closed'); assert.equal(p.isOpen, false)
  await b.read('uno', p); assert.equal(state('uno'), 'open'); await b.stop('uno'); assert.equal(p.isOpen, false)
  const q = new FakePort({ busy: 99 }); r = b.read('uno', q, 5); await wait(30); await b.stop('uno'); await r; assert.equal(state('uno'), 'closed'); assert.equal(b.links.get('uno').detail, null)
  const late = new FakePort(), slowly = late.open.bind(late); late.open = async o => { await wait(5200); return slowly(o) }; await b.read('uno', late); assert.equal(state('uno'), 'failed'); await until(() => late.opens.length && !late.isOpen); assert.equal(late.isOpen, false, 'a port that opens too late is closed again'); assert.equal(late.opens.length, 1)
})
test('two adapters of the same kind are not mixed up when they come back', async () => {
  const same = { vendor: 0x1a86, product: 0x7523 }, start = async () => { const x = boards(), pico = new FakePort(same), uno = new FakePort(same); await x.b.read('pico', pico); await x.b.read('uno', uno); return { ...x, pico, uno } }
  const again = p => Object.assign(p, { present: true, isOpen: false })
  let x = await start(); x.pico.unplug(); x.uno.unplug(); await until(() => x.state('pico') === 'gone' && x.state('uno') === 'gone')
  await x.plug(again(x.uno)); assert.equal(x.state('pico'), 'gone'); await x.plug(again(x.pico)); for (const t of ['pico', 'uno']) { assert.equal(x.b.links.get(t).port, x[t]); assert.equal(x.state(t), 'open') } await x.b.stop('pico'); await x.b.stop('uno')
  x = await start(); x.pico.unplug(); x.uno.unplug(); await until(() => x.state('pico') === 'gone' && x.state('uno') === 'gone')               // new objects for the same ports
  const a = new FakePort(same), c = new FakePort(same); await x.plug(a); await x.plug(c); assert.ok(!a.isOpen && !c.isOpen); for (const t of ['pico', 'uno']) assert.match(x.b.links.get(t).detail, /not clear which one is back\. Connect each/)
  await x.b.read('pico', a); await x.b.read('uno', c); c.unplug(); await until(() => x.state('uno') === 'gone'); const d = new FakePort(same); await x.plug(d); assert.equal(x.b.links.get('uno').port, d, 'only one is missing'); assert.equal(x.b.links.get('pico').port, a); await x.b.stop('pico'); await x.b.stop('uno')
  for (const own of [true, false]) {                                                                                  // the Uno was disconnected here, then both were unplugged
    x = await start(); await x.b.stop('uno'); x.pico.unplug(); x.uno.unplug(); x.pico.connected = x.uno.connected = false; await until(() => x.state('pico') === 'gone'); const back = own ? again(x.uno) : new FakePort(same)
    await x.plug(back); assert.equal(back.isOpen, false, 'it may be the port of the Uno'); assert.deepEqual([x.state('pico'), x.state('uno')], ['gone', 'closed'])
  }
  x = await start(); await x.b.read('uno', x.pico); assert.equal(x.state('pico'), 'closed'); x.pico.unplug(); x.pico.connected = false; await until(() => x.state('uno') === 'gone'); const e = new FakePort(same); await x.plug(e); assert.equal(x.b.links.get('uno').port, e, 'one port that two boards have used is one port'); await x.b.stop('uno')
})
