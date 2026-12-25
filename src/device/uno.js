// SPDX-License-Identifier: AGPL-3.0-or-later
// Writes a program to an Arduino Uno through its bootloader. What is sent when, and what the answers mean, is decided in Ada:
// ada/devices/devices-stk500.ads. This passes the bytes to the serial port and back.
import { load } from '../core/ada.js'
import { UploadError } from './pico.js'
import { Line } from './serial.js'

const sleep = ms => new Promise(r => setTimeout(r, ms))
/** Write an image, compare, and start it. progress(step, 0..1). pace shortens the waiting, for tests. The port is closed afterwards, also if it fails. */
export async function write(port, image, progress = () => {}, { pace = 1 } = {}) {
  const ada = await load('devices'), id = ada.exchange('stk500.start', null, image).value, line = new Line(port); let event = 'start', data
  try {
    for (;;) {
      const r = ada.exchange('stk500.next', { id, event }, data), now = r.value; event = 'quiet'; data = undefined
      if (now.error) throw new UploadError(now.error.title, now.error.message)
      if (now.step) progress(now.step, now.at / 1000)
      if (now.done) return
      if (now.baud) await line.open(now.baud)
      if ('signals' in now) await line.signals(now.signals)
      if (r.data.length) await line.send(r.data)
      if (now.pause) { await sleep(pace * now.pause); line.take(); if (line.lost) throw line.lost }
      if (now.wait) { data = await line.wait(pace * now.wait) ?? undefined; if (data) event = 'data' }
    }
  } finally { await line.close(); ada.call('stk500.end', { id }) }
}
