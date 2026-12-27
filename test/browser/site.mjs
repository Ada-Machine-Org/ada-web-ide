// SPDX-License-Identifier: AGPL-3.0-or-later
// The published site for the scenes about working offline: under a sub-path, with other versions, gone, or not answering at all.
// It is separate from the server of the other scenes, which offers no copy, so that those always meet the files as they are.
import http from 'node:http'
import fs from 'node:fs'
import path from 'node:path'
import { ROOT, listing, paths } from '../../tools/site.mjs'
const TYPES = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css', '.txt': 'text/plain', '.json': 'application/json', '.webmanifest': 'application/manifest+json', '.woff2': 'font/woff2', '.png': 'image/png' }

export class Site {
  /** changes: { path: f(bytes) -> bytes } */
  constructor(base = '/ada-web-ide/') { this.base = base; this.port = 0; this.asked = []; this.publish({}) }
  /** Another version. list false: one from before there were copies */
  publish(changes, list = true) { this.changes = changes; const now = p => { const b = fs.readFileSync(path.join(ROOT, p)); return changes[p] ? Buffer.from(changes[p](b)) : b }; this.read = now; this.names = new Set(paths()); this.list = list ? listing(ROOT, now) : null; return this }
  get url() { return `http://localhost:${this.port}${this.base}` }
  async up() {
    this.server = http.createServer((q, r) => {
      const p = decodeURIComponent(new URL(q.url, 'http://x').pathname), name = p.slice(this.base.length).replace(/(^|\/)$/, '$1index.html'); this.asked.push(q.url)
      if (this.fail?.test(p)) { this.fail = null; return r.writeHead(503, { 'cache-control': 'max-age=600' }).end('Not now') }
      if (!p.startsWith(this.base) || !(name === 'files.json' && this.base !== '/' ? this.list : this.names.has(name)) || (name === 'sw.js' && !this.list)) return r.writeHead(404).end('Not found')
      const b = name === 'files.json' && this.base !== '/' ? Buffer.from(JSON.stringify(this.list)) : this.read(name); r.writeHead(200, { 'content-type': TYPES[path.extname(name)] || 'application/octet-stream', 'content-length': b.length, 'cache-control': 'max-age=600' }).end(b)
    }); await new Promise(ok => this.server.listen(this.port, '127.0.0.1', ok)); this.port = this.server.address().port; return this
  }
  /** No server any more: connections are refused, whatever the browser thinks of the network. */
  async down() { const s = this.server; this.server = null; if (!s) return; const done = new Promise(ok => s.close(ok)); s.closeAllConnections(); await done }
}
/** A site as tools/pages.mjs wrote it, at the root of its server: the release, and the beta under beta/ */
export class Folder extends Site {
  constructor(dir) { super('/'); this.dir = dir; this.list = {}; const at = n => path.join(this.dir, n); this.names = { has: n => fs.existsSync(at(n)) && fs.statSync(at(n)).isFile() }; this.read = n => fs.readFileSync(at(n)) }
}
