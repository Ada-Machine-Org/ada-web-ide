// SPDX-License-Identifier: AGPL-3.0-or-later
// Reads what an image for the Pico printed in the emulator (run-pico.mjs) with the monitor's decoder, also when it is connected in the middle.
// node pico-log.mjs serial-output
import fs from 'node:fs'
import { load } from '../../src/core/ada.js'
const data = new Uint8Array(fs.readFileSync(process.argv[2])), ada = await load('devices'), known = [0x1000, 0x1001, 0x1002, 0x1003]
const read = (from, size) => { const id = ada.call('monitor.start', { known, crates: ['bme280'] }), rows = []; for (let i = from; i < data.length; i += size) rows.push(...ada.exchange('monitor.feed', { id, quiet: 1 }, data.slice(i, i + size)).value.rows); return rows }
const all = read(0, data.length), events = all.filter(r => r.kind === 'event'); let ok = events.length > 2 && events.length === all.length && events.length === Math.floor(data.length / 7) && events.every(r => r.event === 0x1000 && r.value === 2508)
for (let cut = 1; cut < 7; cut++) { const r = read(cut, 5).filter(x => x.kind === 'event'); ok &&= JSON.stringify(r) === JSON.stringify(events.slice(1)) }
console.log(ok ? 'ok   ' : 'FAIL ', `${data.length} bytes, ${events.length} events:`, JSON.stringify(events[0]), '; also from the middle of the first one'); process.exit(ok ? 0 : 1)
