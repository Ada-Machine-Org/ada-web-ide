// SPDX-License-Identifier: AGPL-3.0-or-later
// GitHub and GitLab as far as the IDE uses them, after their API documentation and real answers; and a folder in memory.
import { createHash } from 'node:crypto'
const sha = s => createHash('sha1').update(s).digest('hex'), blobSha = t => { const b = Buffer.from(t); return sha(Buffer.concat([Buffer.from(`blob ${b.length}\0`), b])) }
let n = 0

/** A repository with commits: { sha: { files: { path: text }, parent, message, at: { path: sha of the last commit that changed it } } } */
export class Repo {
  constructor(files, { branch = 'main', ...more } = {}) { this.default = branch; this.commits = {}; this.branches = {}; this.trees = {}; this.blobs = {}; this.protected = []; Object.assign(this, more); if (files) this.push(files, { message: 'Start', branch }) }
  /** changes: { path: text or null } */
  push(changes, { branch = this.default, message = 'Change', parent = this.branches[branch] } = {}) { const c = this.commit(changes, message, parent); this.branches[branch] = c; return c }
  commit(changes, message, parent) {
    const was = this.commits[parent] || { files: {}, at: {} }, id = sha(`commit ${++n}`), files = { ...was.files }, at = { ...was.at }
    for (const [p, t] of Object.entries(changes)) { if (t === null) { delete files[p]; delete at[p] } else if (files[p] !== t) { files[p] = t; at[p] = id } }
    this.commits[id] = { files, at, parent, message }; for (const t of Object.values(files)) this.blobs[blobSha(t)] = t; return id
  }
  files(branch = this.default) { return this.commits[this.branches[branch]].files }
  isAncestor(a, b) { for (let c = b; c; c = this.commits[c].parent) if (c === a) return true; return false }
}
class Host {
  constructor(repos, tokens = {}) { this.repos = repos; this.tokens = tokens; this.log = []; this.left = Infinity }
  /** -> { status, headers, body } */
  handle(method, url, headers = {}, body = '') {
    const u = new URL(url), given = (Object.entries(headers).find(([k]) => k.toLowerCase() === 'authorization')?.[1] || '').replace(/^Bearer /, ''), path = u.pathname.slice(new URL(this.api).pathname.replace(/\/$/, '').length)
    this.log.push({ method, url, path, given }); this.before?.(method, path)
    const answer = (status, data, more = {}) => ({ status, headers: { 'access-control-allow-origin': '*', 'access-control-expose-headers': 'X-RateLimit-Remaining, X-RateLimit-Reset, Retry-After', 'content-type': 'application/json', ...more }, body: typeof data === 'string' ? data : JSON.stringify(data) })
    if (method === 'OPTIONS') return answer(204, '', { 'access-control-allow-headers': 'authorization,content-type', 'access-control-allow-methods': 'GET, POST, PATCH, PUT, DELETE' })
    if (this.left-- <= 0) return this.limited(answer)
    const who = given ? this.tokens[given] : null; if (given && !who) return answer(401, { message: this.badToken })
    try { return answer(...this.route(method, path, u.searchParams, who, body ? JSON.parse(body) : null)) } catch (e) { if (Array.isArray(e)) return answer(...e); throw e }
  }
  /** The repository if this person may see it; to write, the token needs that right too. */
  repo(name, who, write) {
    const r = this.repos[name], right = who?.repos[name]; if (!r || (r.private && !right)) throw this.none
    if (write && !who) throw [401, { message: this.noToken }]; if (write && right !== 'write') throw this.noRight; return r
  }
  paged(list, q) { const per = +(q.get('per_page') || 30), page = +(q.get('page') || 1); return [200, list.slice(per * (page - 1), per * page)] }
}
export class FakeGitHub extends Host {
  api = 'https://api.github.com'; badToken = 'Bad credentials'; noToken = 'Requires authentication'; none = [404, { message: 'Not Found' }]; noRight = [403, { message: 'Resource not accessible by personal access token' }]
  limited(answer) { return answer(403, { message: 'API rate limit exceeded for 192.0.2.1.' }, { 'x-ratelimit-remaining': '0', 'x-ratelimit-reset': '1798241069' }) }
  route(method, path, q, who, body) {
    if (path === '/user/repos') return this.paged(Object.keys(who.repos).map(r => ({ full_name: r, private: !!this.repos[r].private, description: null })), q)
    const m = /^\/repos\/([^/]+\/[^/]+)(.*)$/.exec(path); if (!m) throw this.none
    const r = this.repo(m[1], who, method !== 'GET'), rest = decodeURIComponent(m[2]), empty = !Object.keys(r.commits).length, find = re => re.exec(rest)?.[1]; let x
    const listed = files => ({ truncated: !!r.truncated, tree: Object.entries(files).map(([path, t]) => ({ path, mode: '100644', type: 'blob', sha: blobSha(t) })) })
    if (method === 'GET') {
      if (rest === '') return [200, { full_name: m[1], default_branch: r.default, private: !!r.private }]
      if (rest === '/branches') return this.paged(Object.entries(r.branches).map(([name, sha]) => ({ name, commit: { sha } })), q)
      if (empty) return [409, { message: 'Git Repository is empty.' }]
      if ((x = find(/^\/git\/ref\/heads\/(.+)$/))) return r.branches[x] ? [200, { ref: `refs/heads/${x}`, object: { type: 'commit', sha: r.branches[x] } }] : this.none
      if ((x = find(/^\/git\/commits\/(\w+)$/))) return [200, { sha: x, tree: { sha: `t${x.slice(1)}` } }]
      if ((x = find(/^\/git\/trees\/t(\w+)$/))) return [200, listed(r.commits[Object.keys(r.commits).find(c => c.slice(1) === x)].files)]
      if ((x = /^\/git\/trees\/(\w+):(.+)$/.exec(rest))) return [200, { ...listed(Object.fromEntries(Object.entries(r.commits[x[1]].files).filter(([p]) => p.startsWith(x[2] + '/')).map(([p, t]) => [p.slice(x[2].length + 1), t]))), truncated: false }]
      if ((x = find(/^\/git\/blobs\/(\w+)$/))) return r.blobs[x] === undefined ? this.none : [200, { encoding: 'base64', content: Buffer.from(r.blobs[x]).toString('base64').replace(/(.{60})/g, '$1\n') }]
    }
    if (method === 'PUT' && (x = find(/^\/contents\/(.+)$/))) { const c = r.push({ [x]: Buffer.from(body.content, 'base64').toString() }, { branch: body.branch, message: body.message }); return [201, { commit: { sha: c, tree: { sha: `t${c.slice(1)}` } } }] }
    if (empty) return [409, { message: 'Git Repository is empty.' }]
    if (method === 'POST' && rest === '/git/blobs') { const id = blobSha(body.content); r.blobs[id] = body.content; return [201, { sha: id }] }
    if (method === 'POST' && rest === '/git/trees') {
      const base = r.commits[Object.keys(r.commits).find(c => c.slice(1) === body.base_tree.slice(1))]; if (body.tree.some(f => f.path.startsWith('.github/workflows/')) && !who.workflows) throw this.noRight
      const changes = Object.fromEntries(body.tree.map(f => { if (f.sha === null && !(f.path in base.files)) throw [422, { message: 'GitRPC::BadObjectState' }]; return [f.path, f.sha === null ? null : r.blobs[f.sha]] })), id = sha(`tree ${++n}`); r.trees[id] = { changes }; return [201, { sha: id }]
    }
    if (method === 'POST' && rest === '/git/commits') return [201, { sha: r.commit(r.trees[body.tree].changes, body.message, body.parents[0]) }]
    if (method === 'POST' && rest === '/git/refs') { x = body.ref.replace('refs/heads/', ''); if (r.branches[x]) throw [422, { message: 'Reference already exists' }]; r.branches[x] = body.sha; return [201, {}] }
    if (method === 'PATCH' && (x = find(/^\/git\/refs\/heads\/(.+)$/))) {
      if (r.protected.includes(x)) throw [422, { message: 'Repository rule violations found\n\nChanges must be made through a pull request.' }]
      if (!r.isAncestor(r.branches[x], body.sha)) { if (body.force) throw new Error('never force'); throw [422, { message: 'Update is not a fast forward' }] } r.branches[x] = body.sha; return [200, {}]
    }
    throw this.none
  }
}
export class FakeGitLab extends Host {
  api = 'https://gitlab.com/api/v4'; badToken = '401 Unauthorized'; noToken = '401 Unauthorized'; none = [404, { message: '404 Project Not Found' }]; noRight = [403, { error: 'insufficient_scope', error_description: 'The request requires higher privileges than provided by the access token.', scope: 'api' }]
  limited(answer) { return answer(429, 'Retry later\n', { 'retry-after': '55', 'content-type': 'text/plain' }) }
  route(method, path, q, who, body) {
    const shown = r => ({ path_with_namespace: r, default_branch: Object.keys(this.repos[r].commits).length ? this.repos[r].default : null, visibility: this.repos[r].private ? 'private' : 'public', description: '' })
    if (path === '/projects') return this.paged(Object.keys(who.repos).map(shown), q)
    const m = /^\/projects\/([^/]+)(.*)$/.exec(path); if (!m) throw this.none
    const name = decodeURIComponent(m[1]), r = this.repo(name, who, method !== 'GET'), rest = m[2], find = re => { const f = re.exec(rest)?.[1]; return f && decodeURIComponent(f) }, at = c => r.commits[r.branches[c] || c]; let x
    if (method === 'GET') {
      if (rest === '') return [200, shown(name)]
      if (rest === '/repository/branches') return this.paged(Object.entries(r.branches).map(([name, id]) => ({ name, commit: { id } })), q)
      if ((x = find(/^\/repository\/branches\/([^/]+)$/))) return r.branches[x] ? [200, { name: x, commit: { id: r.branches[x] } }] : [404, { message: '404 Branch Not Found' }]
      if (rest === '/repository/tree') return this.paged(Object.entries(at(q.get('ref')).files).filter(([p]) => !q.get('path') || p.startsWith(q.get('path') + '/')).map(([p, t]) => ({ id: blobSha(t), type: 'blob', path: p, mode: '100644' })), q)
      if ((x = find(/^\/repository\/files\/([^/]+)$/))) { const c = at(q.get('ref')); return c.files[x] === undefined ? [404, { message: '404 File Not Found' }] : [200, { file_path: x, encoding: 'base64', content: Buffer.from(c.files[x]).toString('base64'), blob_id: blobSha(c.files[x]), last_commit_id: c.at[x] }] }
    }
    if (method === 'POST' && rest === '/repository/commits') {
      if (body.start_sha && r.branches[body.branch]) throw [400, { message: `A branch called '${body.branch}' already exists. Switch to that branch in order to make changes` }]
      if (r.protected.includes(body.branch)) throw [403, { message: 'You are not allowed to push into this branch' }]
      const c = at(body.start_sha || body.branch) || { files: {}, at: {} }, changes = {}
      for (const a of body.actions) {
        if (a.action === 'create' && c.files[a.file_path] !== undefined) throw [400, { message: 'A file with this name already exists' }]
        if (a.action !== 'create' && c.files[a.file_path] === undefined) throw [400, { message: "A file with this name doesn't exist" }]
        if (a.action !== 'create' && a.last_commit_id !== c.at[a.file_path]) throw [400, { message: `The file has changed since you started editing it: ${a.file_path}` }]
        changes[a.file_path] = a.action === 'delete' ? null : a.content
      }
      return [201, { id: r.push(changes, { branch: body.branch, message: body.commit_message, parent: body.start_sha || r.branches[body.branch] }) }]
    }
    throw this.none
  }
}
/** Puts the hosts in the place of fetch. */
export const install = (...hosts) => { globalThis.fetch = async (url, { method = 'GET', headers, body } = {}) => { const h = hosts.find(h => url.startsWith(h.api)); if (!h) throw new TypeError(`no such host: ${url}`); const r = h.handle(method, url, headers, body); return new Response(r.status === 204 ? null : r.body, r) } }

const gone = () => { throw Object.assign(new Error('not found'), { name: 'NotFoundError' }) }
/** A folder: { name: text, bytes or folder } */
export class FakeFolder {
  kind = 'directory'
  constructor(files = {}, name = 'station') { this.name = name; this.at = new Map(); this.log = []; for (const [p, t] of Object.entries(files)) this.put(p, t) }
  put(path, text) { const [a, ...b] = path.split('/'); if (!b.length) { text === null ? this.at.delete(a) : this.at.set(a, text) } else { if (!this.at.has(a)) this.at.set(a, Object.assign(new FakeFolder({}, a), { log: this.log })); this.at.get(a).put(b.join('/'), text) } }
  all(at = '') { return Object.assign({}, ...[...this.at].map(([n, x]) => x instanceof FakeFolder ? x.all(`${at}${n}/`) : { [at + n]: x })) }
  async *entries() { for (const [n, x] of [...this.at]) yield [n, x instanceof FakeFolder ? x : { kind: 'file', name: n }] }
  async getDirectoryHandle(n, { create } = {}) { if (!this.at.has(n)) { if (!create) gone(); this.at.set(n, Object.assign(new FakeFolder({}, n), { log: this.log })) } return this.at.get(n) }
  async getFileHandle(n, { create } = {}) {
    if (!this.at.has(n)) { if (!create) gone(); this.at.set(n, '') } const dir = this
    return { kind: 'file', getFile: async () => new Blob([dir.at.get(n)]), createWritable: async () => { let t = ''; dir.onWrite?.(n); return { write: async s => { t += s }, close: async () => { dir.log.push(n); dir.at.set(n, t) }, abort: async () => {} } } }
  }
  async removeEntry(n) { if (!this.at.delete(n)) gone(); this.log.push(`-${n}`) }
}
