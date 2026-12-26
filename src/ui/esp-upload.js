// SPDX-License-Identifier: AGPL-3.0-or-later
// Upload to a real ESP32-C3: finds the board, says what goes on and what to do when it does not work.
import * as esp from '../device/esp.js'

/** Boards that turned out to be another chip, or locked. They look like an ESP32-C3 from outside, so they are only tried again if someone chooses them. */
const unfit = new WeakSet()
/** set(o): show it with this target. alive(): the build still counts. stale(): the source has changed. claim(port): takes the port from the monitor, false if an ESP32-C3 is being written already; claim(null) when done. */
export async function espUpload({ image, set, alive, stale, claim, done }) {
  const again = () => ({ label: 'Try again', run: start }), ask = { label: 'Connect ESP32-C3', run: choose }
  async function run(port) {
    if (!alive()) return
    if (stale()) return set({ state: 'failed', step: 'Not uploaded', detail: 'The source has changed since this build. Press Upload again.', action: null })
    if (!await claim(port)) return
    try {
      const r = await esp.write(port, image, (step, at) => set({ state: 'run', writing: true, step: `Upload: ${step}`, at, action: null, detail: 'Leave the board connected.' }))
      set({ state: 'done', writing: false, step: r.started ? 'Written, started on the ESP32-C3' : 'Written and compared', detail: r.text, action: null, real: r.started }); if (alive()) done()
    } catch (e) {
      if (!(e instanceof esp.UploadError)) { set({ state: 'failed', writing: false, step: 'The upload stopped', detail: e.message, action: again() }); throw e }
      if (e.unfit) unfit.add(port); console.info(e.title, e.cause || ''); set({ state: 'failed', writing: false, step: e.title, detail: e.message, action: again() })
    } finally { claim(null) }
  }
  async function choose() {
    const port = await esp.choose(); if (port) return run(port)
    if (alive()) set({ detail: 'No board chosen. It is in the list as "USB JTAG/serial debug unit", or under the name of its USB-serial adapter. If it is missing, try another cable: some only charge.' })
  }
  async function start() {
    if (!isSecureContext) return set({ state: 'failed', step: 'Compiled, but serial ports need a secure connection', detail: `The browser blocks them on pages opened with http. Open https://${location.host}${location.pathname} instead, or save the BIN file and write it with esptool.`, action: null })
    if (!esp.supported()) return set({ state: 'failed', step: 'Compiled, but this browser cannot reach serial ports', detail: 'Use Chrome or Edge on a computer, or save the BIN file and write it with esptool.', action: null })
    const there = (await esp.known()).filter(p => !unfit.has(p)); if (!alive()) return; if (there.length === 1) return run(there[0])
    set({ state: 'wait', step: 'Compiled, waiting for the board', detail: 'Plug in the board. The program on it is replaced.', action: ask })
  }
  await start()
}
