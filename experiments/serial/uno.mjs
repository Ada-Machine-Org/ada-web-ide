// SPDX-License-Identifier: AGPL-3.0-or-later
// Uploads images to an Uno in simavr that runs a real bootloader, with the code of the page, then reads what the program reports.
// WORK=... node uno.mjs bootloader.hex image.hex [seconds to listen] [how: "noise" lets a program talk before the upload, "broken" cuts one off]
import fs from 'node:fs'
import path from 'node:path'
import { UnoPort } from './uno-port.mjs'
import { write } from '../../src/device/uno.js'
import { Monitor } from '../../src/device/monitor.js'

const { WORK } = process.env, [boot, hex, secs = '4', how = ''] = process.argv.slice(2), wait = ms => new Promise(r => setTimeout(r, ms))
const image = f => { const b = []; for (const l of fs.readFileSync(f, 'latin1').split(/\r?\n/)) { const x = Buffer.from(l.slice(1), 'hex'); if (x[3] === 0) x.subarray(4, 4 + x[0]).forEach((v, i) => { b[x[1] * 256 + x[2] + i] = v }) } return Uint8Array.from(b, x => x ?? 255) }
const bytes = image(hex), dump = path.join(WORK, `flash-${process.pid}.bin`), port = new UnoPort(path.join(WORK, 'uno-board'), boot, dump), upload = async (img = bytes) => { const steps = [], t = performance.now(); await write(port, img, s => { if (steps.at(-1) !== s) steps.push(s) }); return `${img.length} bytes, ${steps.join(' ')}, ${((performance.now() - t) / 1000).toFixed(1)} s, ${port.rate} baud` }
const same = async () => { const f = fs.readFileSync(dump); return bytes.every((x, i) => f[i] === x) }
let ok = true; const check = (what, good) => { ok &&= good; console.log(good ? 'ok   ' : 'FAIL ', what) }
await wait(300); if (how === 'noise') { await upload(); await wait(1500) }
if (how === 'broken') {
  const send = port.tell.bind(port); let n = 0; port.tell = (...b) => { if (b[0] === 0x53 && ++n > 14) return; send(...b) }         // the cable breaks after a few pages
  const e = await upload().then(() => null, e => e); check(`broken off: ${e?.title}: ${e?.message}`, /stopped/.test(e?.title)); port.tell = send
  const leds = port.leds; await wait(2500); const quiet = port.leds - leds; await port.open({ baudRate: 115200 }); await port.close(); await wait(50); const f = fs.readFileSync(dump); check(`the half program does not run: first page is a jump to itself, ${quiet} LED changes of the bootloader`, f.subarray(0, 128).every((x, i) => x === (i % 2 ? 0xcf : 0xff)))
}
check(await upload(), true)
const rows = [], m = new Monitor(port, { baud: 9600, known: [0x1000, 0x1001, 0x1002, 0x1003], crates: ['bme280'], rows: l => rows.push(...l) }); await m.open(); const leds = port.leds; await wait(+secs * 1000); await m.close()
console.log(`      ${port.leds - leds} LED changes, ${port.resets} resets, ${rows.length} rows:`, rows.slice(0, 5).map(r => JSON.stringify(r)).join(' ')); await port.end()
check('the flash memory holds the image', await same()); fs.rmSync(dump); process.exit(ok ? 0 : 1)
