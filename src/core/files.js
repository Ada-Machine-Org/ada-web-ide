// SPDX-License-Identifier: AGPL-3.0-or-later
// Where the large files of the IDE are: the compiler, the Ada modules, data. A published site keeps them under a name with their
// checksum, which release and beta share and which a new version leaves alone if nothing has changed. tools/site.mjs does that.
import { FILES } from './version.js'

const ROOT = new URL('../../', import.meta.url), hashed = path => Object.hasOwn(FILES, path)
/** path: as in the repository -> URL */
export const at = path => new URL(hashed(path) ? FILES[path] : path, ROOT)
/** The site was published anew without a file that this page needs. */
export class Outdated extends Error { constructor() { super('The IDE has been updated on the server. Load the page again to go on.') } }
/**
 * Gets one. A file with its checksum in the address never changes, so what the browser has of it is good, however old. Unless that is
 * an error: the browser keeps those too, and would answer with it for ever.
 */
export async function get(path) {
  const url = at(path); if (!hashed(path)) return fetch(url)
  let r = await fetch(url, { cache: 'force-cache' }); if (!r.ok) r = await fetch(url, { cache: 'reload' })
  if (r.status === 404 && await renewed()) throw new Outdated(); return r
}
/** Whether the server has another version by now. If so, its small files replace those the browser has, so that loading the page again opens it as a whole. */
async function renewed() {
  try {
    const l = await (await fetch(new URL('files.json', ROOT), { cache: 'no-store' })).json(), all = Object.entries(FILES); if (all.every(([p, a]) => l.files[p]?.[2] === a)) return false
    await Promise.all(Object.keys(l.files).filter(p => !l.files[p][2]).map(p => fetch(new URL(p, ROOT), { cache: 'reload' }).then(r => r.arrayBuffer()))); return true
  } catch { return false }
}
