// SPDX-License-Identifier: AGPL-3.0-or-later
// Dialogs and commands around storing a project: open, commit or save, get changes, conflicts, reconnect.
import { h, plural, fitted } from './dom.js'
import { dialog, toast, offline } from './overlays.js'
import { unitCase, settingNames } from './app.js'
import { block } from './code.js'
import { guard, text, cards, picked, link } from './dialogs.js'
import { label } from '../ada/refactor.js'
import { docInfo } from '../platform/project.js'
import { clampProfile, target } from '../platform/targets.js'
import { Storage, StoreProblem, projects, address, branchProblem, merge } from '../storage/storage.js'
import { crateOf } from '../platform/delivery.js'
import { HOSTS, setToken, hasToken } from '../storage/hosts.js'
import * as folder from '../storage/folder.js'

/** What the open project is stored in. app.storage is only its description, which survives a reload. */
let current = null, queue = Promise.resolve()
/** One thing at a time, in the order asked for */
const once = f => { const r = queue.then(f); queue = r.catch(() => {}); return r }
const cap = s => s[0].toUpperCase() + s.slice(1)
const said = e => { if (e instanceof StoreProblem) { console.info(e.message, e.cause || ''); return e.message } console.error(e); return `That did not work: ${e.message}` }
/** Runs f; what goes wrong is shown as a message. */
const tell = f => async (...a) => { try { return await f(...a) } catch (e) { toast(said(e), 'error') } }
/**
 * The same for a button of a dialog, which then stays open. Closing the dialog cancels f(fail, job): job.stop() ends it then.
 * After job.begin(what) it goes on instead, because half a project may be written already, and the person is told so.
 */
const inside = f => async (fail, signal) => {
  let goesOn = false
  const job = { stop: () => { if (!goesOn) signal.throwIfAborted() }, begin: what => { job.stop(); if (!goesOn) signal.addEventListener('abort', () => goesOn && toast(`${what} goes on. A message here will say how it ended.`)); goesOn = true } }
  try { return await f(fail, job) } catch (e) { if (!signal.aborted) return fail(said(e)); if (goesOn) toast(said(e), 'error'); return false } finally { goesOn = false }
}
/** What is on the desk now, to see later whether anybody went on working */
const desk = app => ({ project: app.project, text: JSON.stringify([app.canonicalProject().docs, app.settingsOf()]) })
const untouched = (app, was) => app.project === was.project && desk(app).text === was.text
const where = s => s.kind === 'git' ? `${s.name}, branch ${s.branch}` : `the folder ${s.folder}`
const packs = ids => { const l = [...new Set(ids.map(id => unitCase(docInfo(id).name)))]; return l.length > 3 ? plural(l.length, 'package') : l.join(', ') }
const adopt = (app, storage, store) => { current = { storage, store }; app.away = false }
async function store(app) {
  const s = app.storage; if (current?.storage === s && !app.away) return current.store
  if (s.kind === 'git') { adopt(app, s, new Storage(new HOSTS[s.host](s.name, s.branch), s.root, app.project.name)); return current.store }
  throw new StoreProblem('away', `The folder ${s.folder} is not connected. Press Reconnect.`)
}

// ---- access tokens -----------------------------------------------------------
/** A field for a token, with what it has to allow. host() names the host at any time. */
function tokenField(host) {
  const input = h('input', { id: 'git-token', type: 'password', autocomplete: 'off', spellcheck: 'false' }), help = h('p.dim.fine')
  const show = () => { const H = HOSTS[host()]; help.replaceChildren(H.rights, ' ', link(H.make, `Create one on ${host()}`), `. It identifies you, so it is personal data: it is kept in memory until this page is closed or reloaded, and sent only to ${host()}.`) }; show()
  return { box: [h('label.field', h('span', 'Access token'), input), help], show, use: () => { const t = input.value.trim(); if (t) setToken(host(), t) } }
}

// ---- open ----------------------------------------------------------------------
/** was: the desk when the person agreed to leave the project. If it differs by now, they are asked again. */
async function open(app, was, place, root, name, storage, job) {
  const store = new Storage(place, root, name), o = await store.open(); if (!Object.keys(o.project.docs).length) throw new StoreProblem('missing', 'There are no Ada packages here that the IDE can open.')
  o.project.profile = clampProfile(o.project.profile, o.project.targets); job?.stop()
  const boards = app.renew(o.project); if (boards) o.notes.unshift(boards)
  const show = () => {
    app.load(o.project, { v: 1, root, ...storage }, o.base, o.settings); adopt(app, app.storage, store); if (storage.key) folder.keep(storage.key, place.handle).catch(() => {})
    if (o.notes.length) setTimeout(() => dialog(`${o.project.name} is open`, () => [h('p', 'Some things need your attention:'), h('ul', o.notes.slice(0, 12).map(n => h('li', n)))], [{ label: 'Close', primary: true }])); else toast(`${o.project.name} is open.`)
  }
  if (untouched(app, was)) show(); else setTimeout(() => guard(app, show))
}
const choice = l => cards('root', l.map(p => ({ value: p.root, label: p.root || 'Top folder', note: p.program ? 'Program' : 'Library, without a start procedure' })))
const nothing = 'No Ada project was found here. It needs an alire.toml, or Ada sources in src.'

export const openDisk = app => guard(app, tell(async () => {
  const was = desk(app), handle = await pick(); if (!handle) return
  const place = new folder.Folder(handle), { list } = await projects(place), go = (root, job) => open(app, was, place, root, handle.name, { kind: 'disk', folder: handle.name, key: crypto.randomUUID() }, job)
  if (!list.length) throw new StoreProblem('missing', nothing); if (list.length === 1) return go(list[0].root)
  let dlg; dlg = dialog(`Projects in ${handle.name}`, () => choice(list), [{ label: 'Open', primary: true, run: inside((_, job) => go(picked(dlg, 'root'), job)) }])
}))
/** Chrome's own dialog -> handle, or null if it was closed */
async function pick() {
  if (!folder.supported()) throw new StoreProblem('other', isSecureContext ? 'This browser cannot open folders. Use Chrome or Edge on a computer, or a Git repository.' : 'The browser blocks folders on pages opened with http. Open the page with https.')
  try { return await window.showDirectoryPicker({ id: 'ada-machine', mode: 'readwrite' }) } catch (e) { if (e.name === 'AbortError') return null; throw new StoreProblem('other', `The browser does not open this folder: ${e.message}`, e) }
}

export const openGit = app => guard(app, () => {
  const was = desk(app), [repo, field] = text('git-repo', 'Address of the repository', '', 'text'), host = h('select', { id: 'git-host', 'aria-label': 'Host' }, Object.keys(HOSTS).map(x => h('option', x))), token = tokenField(() => host.value), mine = h('div.cards')
  repo.placeholder = 'https://github.com/owner/name'; host.onchange = () => { token.show(); mine.replaceChildren() }
  repo.oninput = () => { const x = Object.keys(HOSTS).find(x => repo.value.includes(x)); if (x && x !== host.value) { host.value = x; host.onchange() } }
  const list = h('button', { type: 'button', onclick: async () => {
    token.use(); if (!hasToken(host.value)) return mine.replaceChildren(h('p.bad', 'Enter an access token first.')); mine.replaceChildren(h('p.dim', `Asking ${host.value}…`))
    try { const l = await new HOSTS[host.value]('').repositories(); mine.replaceChildren(...(l.length ? l.map(r => h('label.card', h('input', { type: 'radio', name: 'mine', onchange: () => { repo.value = `https://${host.value}/${r.repo}` } }), h('b', r.repo), h('small', [r.private && 'Private', r.note].filter(Boolean).join('. ')))) : [h('p.dim', 'This token covers no repository.')])) } catch (e) { mine.replaceChildren(h('p.bad', said(e))) }
  } }, 'List my repositories')
  dialog('Open from Git', () => [offline(), field, h('p.dim.fine', 'On github.com or gitlab.com. Public repositories open without an account. The host sees your IP address.'),
    h('details', h('summary', 'Private repository, or list my own'), h('div.stack', h('label.field', h('span', 'Host'), host), token.box, h('div', list), mine))],
    [{ label: 'Cancel' }, { label: 'Open', primary: true, run: inside(async (fail, job) => {
      const a = await address(repo.value); if (a.error) return fail(a.error)
      if (host.value === a.host) token.use()
      const place = new HOSTS[a.host](a.repo), info = await place.info(); if (!info.branch) return fail('This repository is still empty. Store a project there with "Store project".')
      const branches = await place.branches(), named = branches.filter(b => a.rest === b || a.rest.startsWith(b + '/')).sort((x, y) => y.length - x.length)[0]
      if (a.rest && !named) return fail(`${a.repo} has no branch ${a.rest}.`)
      const root = named ? a.rest.slice(named.length + 1) : ''; place.branch = named || info.branch; job.stop()
      const found = await projects(place, root), state = b => ({ kind: 'git', host: a.host, name: place.repo, repo: place.web, branch: b }); job.stop()
      if (found.list.length === 1 && (named || branches.length === 1)) return open(app, was, place, found.list[0].root, place.repo.split('/').pop(), state(place.branch), job)
      if (named && root) { const l = found.list.find(p => p.root === root); if (l) return open(app, was, place, root, root, state(named), job) }
      setTimeout(() => chooseIn(app, was, place, branches, found.list, state))
    }) }])
})
/** Branch and project, where there is more than one */
function chooseIn(app, was, place, branches, list, state) {
  let dlg; const box = h('div'), show = l => box.replaceChildren(l.length ? choice(l) : h('p.dim', nothing)); show(list)
  const branch = h('select', { id: 'git-branch', onchange: async () => { place.branch = branch.value; box.replaceChildren(h('p.dim', `Asking ${place.host}…`)); const b = branch.value; try { const { list } = await projects(place); if (b === branch.value) show(list) } catch (e) { box.replaceChildren(h('p.bad', said(e))) } } }, branches.map(b => h('option', b))); branch.value = place.branch
  dlg = dialog(`Open ${place.repo}`, () => [h('label.field', h('span', 'Branch'), branch), box], [{ label: 'Cancel' }, { label: 'Open', primary: true, run: inside((fail, job) => { const root = picked(dlg, 'root'); if (root === undefined) return fail('Choose a project.'); return open(app, was, place, root, (root || place.repo).split('/').pop(), state(place.branch), job) }) }])
}

// ---- store, commit, save ---------------------------------------------------------
/** The one command behind Ctrl+S and the button at the bottom left */
export const save = tell(async app => {
  if (app.storage.kind === 'browser') return first(app)
  if (app.storage.kind === 'disk' && app.away) return once(() => reconnect(app))
  if (!app.changes().length && !app.settingsChanged().length) return toast('Nothing has changed.')
  const p = app.project; return app.storage.kind === 'git' ? commit(app) : once(() => app.project === p && send(app))
})

/** Where a project that is only in this browser goes */
function first(app) {
  let dlg; const [repo, f1] = text('store-repo', 'Address of the repository', '', 'text'), [branch, f2] = text('store-branch', 'Branch', 'main'), host = () => repo.value.includes('gitlab.com') ? 'gitlab.com' : 'github.com', token = tokenField(host)
  const git = h('div.stack', offline(), f1, f2, token.box, h('p.dim.fine', `The repository has to exist already; an empty one is best. ${VISIBLE}`)), turn = () => { git.hidden = picked(dlg, 'place') !== 'git' }
  repo.placeholder = 'https://github.com/owner/name'; repo.oninput = token.show
  dlg = dialog('Store project', () => [cards('place', [{ value: 'disk', label: 'Folder on this computer', note: 'Choose or create an empty folder. In Chrome and Edge.' }, { value: 'git', label: 'Git repository', note: 'On github.com or gitlab.com.' }]), git], [{ label: 'Cancel' }, { label: 'Store', primary: true, run: inside(async (fail, job) => {
    const p = app.project; let place, storage, message
    if (picked(dlg, 'place') === 'disk') { const handle = await pick(); if (!handle) return false; place = new folder.Folder(handle); storage = { kind: 'disk', folder: handle.name, key: crypto.randomUUID() } } else {
      const a = await address(repo.value); if (a.error) return fail(a.error); const b = branch.value.trim(), bad = await branchProblem(b); if (bad) return fail(bad)
      token.use(); if (!hasToken(a.host)) return fail(`To write to ${a.host}, an access token is needed.`); place = new HOSTS[a.host](a.repo, b); await place.info(); storage = { kind: 'git', host: a.host, name: place.repo, repo: place.web, branch: b }; message = `Add ${p.name}`
    }
    storage = { v: 1, root: '', ...storage }
    await once(async () => {
      job.stop(); if (app.storage.kind !== 'browser') throw new StoreProblem('other', `${p.name} is stored in ${where(app.storage)} already.`)
      const s = new Storage(place, '', p.name), mine = app.canonicalProject(), { ci } = await s.commit(mine, null, null, { message, begin: () => job.begin(`Storing ${p.name} in ${where(storage)}`) }); toast(`${p.name} is stored in ${where(storage)}.`)
      if (app.project !== p) return             // another project was opened meanwhile
      p.ci = ci; delete p.folder; app.storage = storage; adopt(app, storage, s); app.stored(mine.docs, { ...app.settingsOf(mine), ci: { ...ci } }); if (storage.key) await folder.keep(storage.key, place.handle).catch(() => {})
    })
  }) }]); dlg.addEventListener('change', turn); turn()
}
const VISIBLE = 'Commits carry the name and e-mail address of your account at the host. In a public repository everyone can read them for good. Set a no-reply address there if you do not want that.'

function commit(app, message = null, branchName = app.storage.branch) {
  const s = app.storage, by = new Map(), set = app.settingsChanged(); for (const c of app.changes()) { const n = docInfo(c.id).name; (by.get(n) || by.set(n, []).get(n)).push(c) }
  const names = [...[...by.keys()].map(unitCase), ...settingNames(set)], [msg, field] = text('commit-msg', 'Message', message ?? `Update ${names.slice(0, 3).join(', ')}${names.length > 3 ? ' and others' : ''}`), [branch, f2] = text('commit-branch', 'Branch', branchName), token = tokenField(() => s.host)
  dialog(`Commit to ${s.name}`, () => [offline(), field, h('ul', [...by].map(([n, l]) => h('li', h('b', unitCase(n)), ' ', h('span.dim', l.every(x => x.state === 'new') ? 'new' : l.every(x => x.state === 'removed') ? 'removed' : [...new Map(l.flatMap(x => x.symbols).map(s => [s.name, s.state === 'changed' ? s.name : `${s.name} (${s.state})`])).values()].join(', ') || 'context'))),
    set.length > 0 && h('li', h('b', 'Project settings'), ' ', h('span.dim', set.filter(k => k !== 'lock').map(k => `${settingNames([k])}: ${[].concat(k === 'ci' ? Object.keys(app.settingsOf().ci) : app.settingsOf()[k]).join(', ') || 'none'}`).concat(set.includes('lock') ? `crates from Alire: ${app.settingsOf().lock.map(r => `${r.name} ${r.version}`).join(', ') || 'none'}` : []).join('; ')))), f2, h('p.dim.fine', 'A new name creates a branch, starting from this one.'), hasToken(s.host) ? h('details', h('summary', 'Use another access token'), h('div.stack', token.box)) : token.box, h('p.dim.fine', VISIBLE)],
    [{ label: 'Cancel' }, { label: 'Commit', primary: true, run: inside(async (fail, job) => {
      const m = msg.value.trim(), b = branch.value.trim(), bad = await branchProblem(b); if (!m) return fail('Say in a few words what changed.'); if (bad) return fail(bad)
      token.use(); if (!hasToken(s.host)) return fail(`To commit to ${s.host}, an access token is needed.`); await once(() => { job.stop(); return send(app, { message: m, branch: b }, job) })
    }) }])
}
/** Stores the changes. If the other side has moved on, both are merged first; the person is asked only where that is not possible. */
async function send(app, how = {}, job = null) {
  const p = app.project, s = await store(app)
  for (let turn = 0; turn < 3; turn++) {
    const mine = app.canonicalProject(), what = app.changeText(), to = `${app.storage.kind === 'git' ? `committed to ${how.branch || app.storage.branch}` : 'saved'}.`
    const r = await s.commit(mine, app.base, app.baseSettings, { ...how, begin: () => job?.begin(`Committing to ${where({ ...app.storage, branch: how.branch })}`) }); if (app.project !== p) return r.moved ? undefined : toast(`${p.name}: ${what || 'changes'} ${to}`)
    if (r.moved) job?.stop(); else {
      if (how.branch && how.branch !== app.storage.branch) { app.storage = { ...app.storage, branch: how.branch }; s.place.branch = how.branch; adopt(app, app.storage, s) }
      p.ci = r.ci; app.stored(mine.docs, { ...app.settingsOf(mine), ci: { ...r.ci } }); return toast(r.files.length ? `${cap(what || 'changes')} ${to}` : what ? `Nothing was written: no file in ${where(app.storage)} had to change.` : 'The other version is the same as yours.')
    }
    if (!await take(app, r.moved, () => tell(once)(() => send(app, how)))) return
    if (!app.changeText()) return toast(`Everything you changed is in ${where(app.storage)} already.`)
  }
  throw new StoreProblem('moved', `Others keep changing ${where(app.storage)}. Try again in a moment.`)
}

// ---- merging ------------------------------------------------------------------------
/** Merges the other version into the draft -> true if that is settled. Else a dialog is open, or problems have to be looked at. */
async function take(app, theirs, then) {
  const p = app.project, base = app.base, settings = app.baseSettings, m = await merge(app.canonicalProject(), base, settings, theirs); if (app.project !== p) return false
  if (!m.conflicts.length) return use(app, m, theirs)
  setTimeout(() => conflicts(app, m.conflicts, theirs, async choices => { const now = await merge(app.canonicalProject(), base, settings, theirs, choices); if (use(app, now, theirs)) setTimeout(then) })); return false
}
function use(app, m, theirs) {
  const count = () => app.errors().length, before = count(), at = app.place(), P = app.project, had = new Set(app.changes().map(c => c.id))
  P.targets = m.project.targets; P.ci = m.project.ci || {}; P.lock = m.project.lock; P.profile = app.wanted = clampProfile(m.project.profile, P.targets); if (!P.targets.includes(app.board)) app.board = P.targets[0]
  app.replaceDocs(m.project.docs, m.project.crates); app.undoStack = []; app.redoStack = []      // Undo would take back the work of others.
  app.base = { ...theirs.base }; app.baseSettings = theirs.settings; app.stale = true
  const b = docInfo(at.doc.startsWith('crate:') ? 'x#spec' : at.doc).board, there = P.docs[at.doc] !== undefined && (!b || P.targets.includes(b)); app.open(there ? at.doc : app.mainDoc() || Object.keys(P.docs)[0], there ? at.tok : null, { history: false, focus: false, length: false }); app.emit('project'); app.save()
  if (m.theirs.length) toast(`${packs(m.theirs)} changed in ${where(app.storage)}. ${had.size ? 'Both versions are merged here.' : 'The new version is shown.'}`)
  if (count() <= before) return true
  toast('Your changes and those of others are merged, but they do not fit together. Look at the problems, then store again.', 'error'); return false
}
function conflicts(app, list, theirs, then) {
  const names = app.storage.kind === 'git' ? 'In the repository' : 'In the folder', shown = (t, ada) => t === null || t === '' ? h('small', 'Removed') : h('div.pre', { tabindex: 0 }, ada ? fitted(() => block(t, Math.min(innerWidth - 20, 720) - 117)) : t.replace(/^\n+|\s+$/g, ''))
  let dlg; dlg = dialog('Both versions changed the same places', () => [h('p', `Somebody changed ${where(app.storage)} since you opened it. ${plural(list.length, 'place')} differ${list.length === 1 ? 's' : ''} in both. Choose which version to keep; the other one is dropped there. Everything else is merged.`),
    list.map((c, i) => h('section.conflict', { role: 'radiogroup', 'aria-label': c.name || c.id }, h('b', c.id ? label(c.id) + (c.name ? `: ${c.name}` : '') : c.name), [['ours', 'Yours'], ['theirs', names]].map(([v, l]) => h('label.card', h('input', { type: 'radio', name: `c${i}`, value: v }), h('b', l), shown(c[v], !!c.id)))))],
    [{ label: 'Cancel' }, { label: 'Merge', primary: true, run: inside(async fail => { const choices = {}; for (const [i, c] of list.entries()) { const v = picked(dlg, `c${i}`); if (!v) return fail(`Choose a version for ${c.name || label(c.id)}.`); choices[c.key] = v } await then(choices) }) }], { wide: true })
}
/** Fetch what others have changed, without storing anything */
export const pull = tell(app => once(async () => {
  if (app.session?.refuses('store')) return
  if (app.storage.kind === 'browser') return toast('This project is only in this browser so far.'); const p = app.project, s = await store(app), theirs = await s.moved(app.base, app.baseSettings); if (app.project !== p) return
  if (!theirs) return toast(`Nothing new in ${where(app.storage)}.`); await take(app, theirs, () => {})
}))

// ---- folders come and go ------------------------------------------------------------------
/** After a load: is the folder still there, and may it be used? */
export async function connect(app) {
  const s = app.storage; if (s?.kind !== 'disk' || current?.storage === s) return
  app.away = true; const handle = await folder.kept(s.key), place = handle && new folder.Folder(handle), ok = place && await place.allowed().catch(() => false); if (app.storage !== s) return
  if (ok) adopt(app, s, new Storage(place, s.root, app.project.name)); app.emit('project'); if (ok) look(app)
}
async function reconnect(app) {
  const p = app.project, s = app.storage; let handle = await folder.kept(s.key); const again = !handle; if (again && !(handle = await pick())) return
  const place = new folder.Folder(handle); if (!await place.allowed(true)) return toast('Without permission the folder cannot be used. The draft stays in this browser.', 'error')
  const store = new Storage(place, s.root, app.project.name), now = await store.open(); if (app.project !== p) return
  const n = Object.keys(now.base).length
  if (!n || (again && await crateOf(now.project) !== await crateOf(app.project))) throw new StoreProblem('missing', `The folder ${handle.name} holds ${n ? `the project ${now.project.name}, not` : 'no packages of'} ${app.project.name}. The draft stays in this browser.`)
  if (again) { app.storage = { ...s, folder: handle.name, key: crypto.randomUUID() }; await folder.keep(app.storage.key, handle).catch(() => {}); app.save() }
  adopt(app, app.storage, store); app.emit('project'); toast(`${cap(where(app.storage))} is connected.`); const theirs = await store.moved(app.base, app.baseSettings, now); if (theirs && app.project === p) await take(app, theirs, () => {})
}
/** Has another program changed the files? Looked at whenever the page gets the focus. A repository is asked only on request. */
let told = ''
export const look = app => once(async () => {
  if (app.storage?.kind !== 'disk' || app.away || current?.storage !== app.storage || document.querySelector('dialog[open]')) return
  const p = app.project
  try {
    const { store } = current; if (!await store.place.allowed()) { app.away = true; return app.emit('project') }
    const theirs = await store.moved(app.base, app.baseSettings); if (!theirs) told = ''; if (!theirs || app.project !== p || document.querySelector('dialog[open]')) return
    if (!app.changeText()) return void await take(app, theirs, () => {})
    const key = JSON.stringify([theirs.base, theirs.settings]); if (key !== told) toast(`Another program changed files in ${where(app.storage)}.`, '', { label: 'Merge', run: () => pull(app) }); told = key
  } catch (e) { const s = said(e); if (e.kind === 'away') { app.away = true; app.emit('project') } if (e.kind === 'unreadable') { if (told !== s) toast(s, 'error'); told = s } }
})
