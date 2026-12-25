// SPDX-License-Identifier: AGPL-3.0-or-later
import { Tools, unpack } from './tools.js'
const t = new Tools(), libraries = {}
onmessage = ({ data: m }) => {
  if (m.modules) { t.modules = m.modules; return }
  if (m.pack) { libraries[m.kit] = unpack(m.pack); return }
  let r; try { t.library = libraries[m.kit]; r = t.exec(m) } catch (e) { r = { code: 135, trap: e.stack, out: '', files: {}, memory: 0 } }
  postMessage(r)
}
postMessage('ready')
