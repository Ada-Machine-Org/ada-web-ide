// SPDX-License-Identifier: AGPL-3.0-or-later
// GitHub and GitLab over their REST APIs, directly from the page. Nobody else is contacted.
// A place offers list(root) -> { head, paths, … }, read(paths, seen) -> { files, unreadable } and write(files, { message, branch }, seen) -> { head }.
import { StoreProblem, textOf, pooled } from './problem.js'

/** Access tokens live here until the page is closed. They go into one header and nowhere else: not into addresses, storage or messages. */
const tokens = new Map()
export const setToken = (host, token) => { token ? tokens.set(host, token) : tokens.delete(host) }
export const hasToken = host => tokens.has(host)

const PAGE = 100, PAGES = 20
const bytesOf = b64 => Uint8Array.from(atob(b64.replace(/\s/g, '')), c => c.charCodeAt(0))
const enc = encodeURIComponent, pathEnc = p => p.split('/').map(enc).join('/')
const clock = s => new Date(s * 1000).toLocaleTimeString([], { hour: '2-digit', minute: '2-digit' })

class Host {
  constructor(repo, branch) { this.repo = repo; this.branch = branch; this.blobs = new Map() }
  /** -> { status, data }. Statuses in `expect` are returned, all others that are not fine become a StoreProblem. */
  async ask(path, { method = 'GET', body, expect = [] } = {}) {
    const token = tokens.get(this.host), headers = {}
    if (token) headers.Authorization = `Bearer ${token}`
    if (body) headers['Content-Type'] = 'application/json'
    let r; try { r = await fetch(this.api + path, { method, headers, body: body && JSON.stringify(body), cache: 'no-store', credentials: 'omit', referrerPolicy: 'no-referrer' }) } catch (e) { throw new StoreProblem('offline', `${this.host} cannot be reached. Check the connection and try again.`, e) }
    const text = await r.text(); let data = null; try { data = JSON.parse(text) } catch { data = { message: text.slice(0, 300) } }
    if (r.ok || expect.includes(r.status)) return { status: r.status, data }
    const said = [data?.message, data?.error_description, data?.error, ...(data?.errors || []).map?.(e => e.message || e) || []].flat().filter(x => typeof x === 'string').join(' ')
    throw this.problem(r, said, method !== 'GET')
  }
  problem(r, said, writing) {
    const reset = r.headers.get('x-ratelimit-reset') || r.headers.get('ratelimit-reset'), wait = r.headers.get('retry-after')
    if (r.status === 429 || (r.status === 403 && (r.headers.get('x-ratelimit-remaining') === '0' || /rate limit/i.test(said)))) {
      const when = wait ? `in ${Math.max(1, Math.ceil(wait / 60))} min` : reset ? `after ${clock(+reset)}` : 'in a few minutes'
      return new StoreProblem('limit', `${this.host} accepts no more requests for now. Try again ${when}.${tokens.has(this.host) ? '' : ' With an access token it allows many more.'}`)
    }
    if (r.status === 401) { tokens.delete(this.host); return new StoreProblem('token', `${this.host} does not accept the access token. It may be mistyped, expired or revoked.`) }
    if (r.status === 404) return new StoreProblem('missing', tokens.has(this.host) ? `${this.host} does not show ${this.repo} to the owner of this token. Check the address, and that the token covers this repository${writing ? ' with the right to write' : ''}.` : `${this.host} shows no public repository ${this.repo}. Check the address. A private one needs an access token.`)
    if (r.status === 403) return new StoreProblem('rights', `${this.host} refuses this. ${this.rights}${said ? ` It says: ${said}` : ''}`)
    if (r.status >= 500) return new StoreProblem('offline', `${this.host} has a problem of its own (${r.status}). Try again later.`)
    return new StoreProblem('other', `${this.host} refuses this (${r.status}).${said ? ` It says: ${said}` : ''}`)
  }
  async pages(path, map) {
    const out = []
    for (let page = 1; page <= PAGES; page++) { const { data } = await this.ask(`${path}${path.includes('?') ? '&' : '?'}per_page=${PAGE}&page=${page}`); out.push(...data.map(map)); if (data.length < PAGE) break }
    return out
  }
  get web() { return `https://${this.host}/${this.repo}` }
  async read(paths, seen) {
    const files = {}, unreadable = []
    await pooled(paths.filter(p => seen.ids[p]), async p => { const id = seen.ids[p]; if (!this.blobs.has(id)) this.blobs.set(id, textOf(await this.bytes(p, id, seen))); const t = this.blobs.get(id); if (t === null) unreadable.push(p); else files[p] = t })
    return { files, unreadable }
  }
}

export class GitHub extends Host {
  host = 'github.com'; api = 'https://api.github.com'
  static rights = 'A fine-grained token for only this repository, with the permission Contents: Read and write. To read a private repository, Contents: Read-only is enough.'
  static make = 'https://github.com/settings/personal-access-tokens/new'
  rights = 'The token needs the permission Contents: Read and write for this repository, and you need the right to push to it.'
  get at() { return `/repos/${pathEnc(this.repo)}` }
  async info() { const { data } = await this.ask(this.at); this.repo = data.full_name || this.repo; return { branch: data.default_branch, private: !!data.private } }
  branches() { return this.pages(`${this.at}/branches`, b => b.name) }
  repositories() { return this.pages('/user/repos?sort=pushed', r => ({ repo: r.full_name, private: !!r.private, note: r.description || '' })) }
  /** also: files outside of root that matter too */
  async list(root = '', also = []) {
    const r = await this.ask(`${this.at}/git/ref/heads/${pathEnc(this.branch)}`, { expect: [404, 409] })
    if (r.status === 409) return { head: null, paths: [], ids: {}, modes: {} }                      // a repository without a commit
    if (r.status === 404) { await this.info(); throw new StoreProblem('missing', `${this.repo} has no branch ${this.branch}.`) }
    const head = r.data.object.sha, tree = (await this.ask(`${this.at}/git/commits/${head}`)).data.tree.sha
    let { data } = await this.ask(`${this.at}/git/trees/${tree}?recursive=1`), under = ''
    if (data.truncated && root) { under = root + '/'; data = (await this.ask(`${this.at}/git/trees/${head}:${pathEnc(root)}?recursive=1`)).data }
    if (data.truncated) throw new StoreProblem('other', `${this.repo} has too many files to be listed in one go.${root ? '' : ' Add the folder of the project to the address: /tree/branch/folder.'}`)
    const blobs = data.tree.filter(x => x.type === 'blob' && x.mode !== '120000')
    const more = under ? await pooled(also, async path => { const r = await this.ask(`${this.at}/contents/${pathEnc(path)}?ref=${head}`, { expect: [404] }); return r.status !== 404 && { path, sha: r.data.sha, mode: '100644' } }) : [], all = [...blobs.map(x => ({ ...x, path: under + x.path })), ...more.filter(Boolean)]
    return { head, tree, paths: all.map(x => x.path), ids: Object.fromEntries(all.map(x => [x.path, x.sha])), modes: Object.fromEntries(all.map(x => [x.path, x.mode])) }
  }
  async bytes(path, id) { return bytesOf((await this.ask(`${this.at}/git/blobs/${id}`)).data.content) }
  async write(files, { message, branch = this.branch }, seen) {
    let { head, tree } = seen, rest = files
    try {
      if (!head) {                               // The Git data API does not work without a first commit. If the rest fails, this file stays: one that an edited package does not change.
        const f = files.find(x => x.path.endsWith('.gitignore')) || files.find(x => !x.doc) || files[0], b = new TextEncoder().encode(f.text)
        const { data } = await this.ask(`${this.at}/contents/${pathEnc(f.path)}`, { method: 'PUT', body: { message, branch, content: btoa(Array.from(b, x => String.fromCharCode(x)).join('')) } })
        head = data.commit.sha; tree = data.commit.tree.sha; rest = files.filter(x => x !== f); if (!rest.length) return { head }
      }
      const items = await pooled(rest, async f => ({ path: f.path, mode: seen.modes[f.path] || '100644', type: 'blob', sha: f.action === 'delete' ? null : (await this.ask(`${this.at}/git/blobs`, { method: 'POST', body: { content: f.text, encoding: 'utf-8' } })).data.sha }))
      const t = (await this.ask(`${this.at}/git/trees`, { method: 'POST', body: { base_tree: tree, tree: items } })).data.sha
      const c = (await this.ask(`${this.at}/git/commits`, { method: 'POST', body: { message, tree: t, parents: [head] } })).data.sha
      if (branch !== this.branch) await this.ask(`${this.at}/git/refs`, { method: 'POST', body: { ref: `refs/heads/${branch}`, sha: c } })
      else await this.ask(`${this.at}/git/refs/heads/${pathEnc(branch)}`, { method: 'PATCH', body: { sha: c, force: false } })
      return { head: c }
    } catch (e) {
      if (/fast.forward/i.test(e.message)) throw new StoreProblem('moved', `Somebody else has just committed to ${branch}. Try again.`, e)
      if (/reference already exists/i.test(e.message)) throw new StoreProblem('other', `There is a branch ${branch} already. Open it from Git, or choose another name.`, e)
      if (/protected branch|rule violation/i.test(e.message)) throw new StoreProblem('rights', `${branch} is protected. Commit to a new branch and merge it on ${this.host}.`, e)
      if (e.kind && files.some(f => f.path.startsWith('.github/workflows/')) && ['rights', 'missing'].includes(e.kind)) throw new StoreProblem('rights', `${e.message} This commit contains a workflow, so the token also needs the permission Workflows: Read and write.`, e)
      throw e
    }
  }
}

export class GitLab extends Host {
  host = 'gitlab.com'; api = 'https://gitlab.com/api/v4'
  static rights = 'A token with the scope api, which GitLab requires for commits. To read a private repository, read_api is enough. A project access token with the role Developer covers only that project.'
  static make = 'https://gitlab.com/-/user_settings/personal_access_tokens'
  rights = 'The token needs the scope api, and you need the role Developer or higher. On a protected branch even that may not be enough: commit to a new branch then.'
  get at() { return `/projects/${enc(this.repo)}` }
  async info() { const { data } = await this.ask(this.at); this.repo = data.path_with_namespace || this.repo; return { branch: data.default_branch || null, private: data.visibility !== 'public' } }
  branches() { return this.pages(`${this.at}/repository/branches`, b => b.name) }
  repositories() { return this.pages('/projects?membership=true&simple=true&order_by=last_activity_at', r => ({ repo: r.path_with_namespace, private: r.visibility ? r.visibility !== 'public' : false, note: r.description || '' })) }
  async list(root = '', also = []) {
    const r = await this.ask(`${this.at}/repository/branches/${enc(this.branch)}`, { expect: [404] })
    if (r.status === 404) { if ((await this.info()).branch === null) return { head: null, paths: [], ids: {} }; throw new StoreProblem('missing', `${this.repo} has no branch ${this.branch}.`) }
    const head = r.data.commit.id, blobs = (await this.pages(`${this.at}/repository/tree?recursive=true&ref=${head}${root ? `&path=${enc(root)}` : ''}`, x => x)).filter(x => x.type === 'blob' && x.mode !== '120000')
    if (blobs.length > PAGE * PAGES * 0.95) throw new StoreProblem('other', `${this.repo} has too many files to be listed.${root ? '' : ' Add the folder of the project to the address: /-/tree/branch/folder.'}`)
    if (root) for (const x of await pooled(also, async path => { const r = await this.ask(`${this.at}/repository/files/${enc(path)}?ref=${enc(head)}`, { expect: [404] }); return r.status !== 404 && { path, id: r.data.blob_id } })) if (x) blobs.push(x)
    return { head, paths: blobs.map(x => x.path), ids: Object.fromEntries(blobs.map(x => [x.path, x.id])) }
  }
  async file(path, ref) { return (await this.ask(`${this.at}/repository/files/${enc(path)}?ref=${enc(ref)}`)).data }
  async bytes(path, id, seen) { return bytesOf((await this.file(path, seen.head)).content) }
  async write(files, { message, branch = this.branch }, seen) {
    // GitLab compares last_commit_id itself, so a file that changed in the meantime is never overwritten.
    const actions = await pooled(files, async f => ({ action: f.action, file_path: f.path, ...(f.action === 'delete' ? {} : { content: f.text }), ...(f.action === 'create' ? {} : { last_commit_id: (await this.file(f.path, seen.head)).last_commit_id }) }))
    try { return { head: (await this.ask(`${this.at}/repository/commits`, { method: 'POST', body: { branch, commit_message: message, actions, ...(branch !== this.branch && seen.head ? { start_sha: seen.head } : {}) } })).data.id } } catch (e) {
      if (/changed since you started|file with this name already exists|file with this name doesn't exist/i.test(e.message)) throw new StoreProblem('moved', `Somebody else has just committed to ${branch}. Try again.`, e)
      if (/branch called .* already exists/i.test(e.message)) throw new StoreProblem('other', `There is a branch ${branch} already. Open it from Git, or choose another name.`, e)
      if (/not allowed to push/i.test(e.message)) throw new StoreProblem('rights', `You may not commit to ${branch}. Commit to a new branch and merge it on ${this.host}.`, e)
      throw e
    }
  }
}
export const HOSTS = { 'github.com': GitHub, 'gitlab.com': GitLab }
