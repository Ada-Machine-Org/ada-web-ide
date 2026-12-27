// SPDX-License-Identifier: AGPL-3.0-or-later
// The other side of aside.js. The name of the worker is that of the module.
import { load } from './ada.js'
onmessage = async ({ data: { id, call, args, data } }) => {
  try { const r = (await load(self.name)).exchange(call, args, data); postMessage({ id, ...r }, [r.data.buffer]) } catch (e) { postMessage({ id, error: { name: e.name, message: e.message } }) }
}
