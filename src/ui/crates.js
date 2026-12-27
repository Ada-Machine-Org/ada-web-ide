// SPDX-License-Identifier: AGPL-3.0-or-later
// Adding crates from Alire: the dialog, and bringing their sources into the project.
import { h, keepFocus, plural } from './dom.js'
import { dialog, toast, offline } from './overlays.js'
import { INDEX, target } from '../platform/targets.js'
import { Alire, AlireError, Store, planned, loaded, isOf, samePlan, hostOf } from '../platform/alire.js'
import { clashes, docInfo } from '../platform/project.js'
import { unitCase } from './app.js'
import { get } from '../core/files.js'

let service = null, busy = null                  // the crate being loaded, one at a time
const alire = app => service ||= new Alire({
  catalogue: async () => { const r = await get('data/crates.json'); if (!r.ok) throw new Error('The list of crates could not be loaded. Check the connection and try again.'); return r.json() },
  own: Object.fromEntries(app.library.crates.filter(c => !c.index).map(c => [c.name, '0.1.0-dev'])),
})
const reserved = app => Object.fromEntries(app.library.crates.filter(c => !c.index).flatMap(c => Object.keys(c.specs).map(f => [f, c.name])))
const say = e => { if (!(e instanceof AlireError)) console.warn(e); return e.message }
/** Sources of crates in this browser: { files, size } */
export const keptCrates = () => (service?.store ?? new Store()).sizes()
export const forgetCrates = () => (service?.store ?? new Store()).clear()
/** Who will be asked for these crates: GitHub has the manifests and most sources. Where the sources of a crate without a plan are is not known yet. */
const askedFor = (app, names) => { const plan = planned(app.project, names), known = names.every(n => plan.some(r => r.name === n) || app.library.crates.some(c => !c.index && c.name === n)), all = !known || plan.some(r => hostOf(r) === 'gitlab.com'); return { from: all ? `GitHub ${known ? 'and' : 'or'} gitlab.com` : 'GitHub', told: `${all ? 'These hosts then see' : 'GitHub then sees'} your IP address and which crates you load.` } }

/** Crates of the project whose sources are not here. */
export const missing = app => { const here = loaded(app.project, app.library).map(c => c.name), need = [...new Set([...app.project.crates, ...planned(app.project).map(r => r.name)])]; return need.filter(n => !here.includes(n) && !app.library.crates.some(c => !c.index && c.name === n)) }
function install(app, crates) {
  const names = crates.map(c => c.name), l = app.library.crates
  l.splice(0, l.length, ...l.filter(c => !c.index || !names.includes(c.name)), ...crates); app.dirty = true
}
/** After a project was opened: crates that were loaded earlier are still in this browser. Nothing is fetched. */
export async function restore(app) {
  const project = app.project, plan = planned(project), l = app.library.crates, fits = l.filter(c => !c.index || plan.some(r => isOf(c, r)))
  if (fits.length !== l.length) { l.splice(0, l.length, ...fits); app.dirty = true; if (app.doc) app.refresh() }
  if (!plan.length || loaded(project, app.library).length === plan.length) return
  try { const crates = await alire(app).sources(plan, reserved(app), { online: false }); if (app.project === project && samePlan(plan, planned(project))) { install(app, crates); app.refresh() } } catch (e) { if (e.kind !== 'missing') console.warn(e) }
}
/** A crate comes as a step that Undo takes back together with its versions. */
const join = (app, name, said, lock) => app.apply({ title: `Add crate ${name}`, said, focus: {}, next: { docs: app.project.docs, crates: [...app.project.crates.filter(n => n !== name), name], lock } })
/** Works out the plan for the project's crates and `name`, and loads what is missing. said(lock) -> what to tell if the crate is new. -> whether that was done */
async function bring(app, name, note, said) {
  const project = app.project, state = () => JSON.stringify([project.crates, project.lock?.crates || []]), was = state(), had = project.crates.includes(name), names = project.crates.filter(n => project.lock?.crates.some(r => r.name === n)); busy = name
  try {
    const { lock, crates } = await alire(app).add(name, names, project.lock, reserved(app), (crate, k, n) => note(`Loading ${crate}, file ${k} of ${n}`))
    if (app.project !== project || (had && !project.crates.includes(name))) return false      // removed meanwhile: it stays away
    if (state() !== was) throw new AlireError('moved', `The crates of this project changed while ${name} was loading. Try again.`, name)
    const twice = had ? null : clashes(project, crates)[0], unit = twice && unitCase(docInfo(twice.doc).name)
    if (twice) throw new AlireError('refused', `This project has ${twice.fixed ? unit : `a package ${unit}`}, and so has crate ${twice.crate}. ${twice.fixed ? 'The two cannot be used together.' : 'Rename yours first.'}`, name)
    install(app, crates); const next = { crates: project.crates, lock }; if (!had) return join(app, name, said(lock), lock)
    if (!samePlan(planned(project), planned(next))) return app.apply({ title: `Load crate ${name}`, focus: {}, next: { ...next, docs: project.docs } })
    project.lock = lock; app.dirty = app.stale = true; app.refresh(); app.emit('project'); app.save(); return true
  } finally { busy = null }
}
/** Loads the sources of crates that are only known by name, after the person asked for it. */
export async function fetchCrates(app, names) {
  if (busy) return toast(`${busy} is still being loaded.`)
  try { for (const n of names.filter(n => app.project.crates.includes(n) && missing(app).some(m => m === n || planned(app.project, [n]).some(r => r.name === m)))) { toast(`Loading ${n} from ${askedFor(app, [n]).from}.`); if (!await bring(app, n, () => {})) return } toast('The sources are here.') } catch (e) { toast(say(e), 'error') }
}
/** Before a build. -> true if everything the plan names is here */
export function complete(app, again) {
  const l = missing(app).filter(n => app.project.lock?.crates.some(r => r.name === n)); if (!l.length) return true
  const { from, told } = askedFor(app, app.project.crates)
  toast(`The sources of ${l.join(', ')} are not in this browser. They can be loaded from ${from}. ${told}`, 'error', { label: `Load from ${from}`, run: async () => { await fetchCrates(app, app.project.crates); if (!missing(app).some(n => l.includes(n))) again() } }); return false
}

export function addCrate(app) {
  if (app.session?.refuses('settings')) return
  let q = '', list, more, timer, turn = 0, hits = [], found = 0, trouble = null, loading = true
  const notes = new Map(), own = app.library.crates.filter(c => !c.index && !/^machine|_hal$/.test(c.name)), names = new Set(app.library.crates.filter(c => !c.index).map(c => c.name))
  const add = async c => {
    notes.set(c.name, { text: 'Looking for versions that fit' }); draw()
    const said = lock => { const also = planned({ crates: [...app.project.crates, c.name], lock }, [c.name]).length - 1; return `${c.name} added${also ? `, with ${plural(also, 'crate')} it needs` : ''}. Write "with" and it completes.` }
    try { if (await bring(app, c.name, text => { notes.set(c.name, { text }); draw() }, said)) notes.delete(c.name) }
    catch (e) { notes.set(c.name, { text: say(e), bad: true, byName: true }); if (!list.isConnected) toast(notes.get(c.name).text, 'error') }      // the dialog was closed meanwhile
    draw()
  }
  const byName = c => { if (join(app, c.name, `${c.name} added by name only. Its names are accepted unchecked, and programs that use it cannot be built here.`)) notes.delete(c.name); draw() }
  const card = c => {
    const has = app.project.crates.includes(c.name), known = INDEX.find(x => x.name === c.name), no = known?.only && app.project.targets.filter(t => !known.only.includes(t)), note = notes.get(c.name) || (c.why && !has ? { text: `Cannot be compiled here: ${c.why}.`, bad: true, byName: true } : null), blocked = has || !!no?.length || !!busy
    return h('div.card.act', h('b', c.name, ' ', h('span.dim', c.version)), h('small', c.description.replace(/\.$/, ''), c.licenses ? `. ${c.licenses}` : '', c.host ? `. Sources on ${c.host}` : '', no?.length ? `. Not for ${no.map(t => target(t).short).join(', ')}: ${known.why}.` : ''),
      !c.why && h('button', { type: 'button', disabled: blocked, 'aria-label': `${has ? 'Added' : 'Add'} ${c.name}`, onclick: () => c.real ? (join(app, c.name, `${c.name} added. Write "with" and it completes.`), draw()) : add(c) }, has ? 'Added' : busy === c.name ? 'Loading' : notes.get(c.name)?.bad ? 'Try again' : 'Add'),
      c.why && has && h('button', { type: 'button', disabled: true }, 'Added'),
      note && h('small', { class: note.bad ? 'bad' : '', role: 'status' }, note.text, note.byName && !has && !no?.length && [' ', h('button.link', { type: 'button', disabled: !!busy, 'aria-label': `Add ${c.name} by name only`, onclick: () => byName(c) }, 'Add by name only')]))
  }
  const draw = () => {
    if (!list) return
    const w = q.toLowerCase(), mine = own.filter(c => (c.name + ' ' + c.description).toLowerCase().includes(w)).map(c => ({ name: c.name, description: c.description, version: 'Ada Machine', real: true }))
    const rest = hits.map(c => names.has(c.name) ? { ...c, why: 'Ada Machine has a crate with this name' } : c)
    keepFocus(list, () => list.replaceChildren(...[...mine, ...rest].map(card)), document.getElementById('crate-q'))
    more.textContent = trouble || (loading ? 'Loading the list of crates' : !q ? 'A few crates made for microcontrollers. Search to see all of the Alire index.' : found > hits.length ? `${found - hits.length} more. Type another word to narrow it down.` : !hits.length && !mine.length ? 'No crate matches. Try a shorter word.' : '')
  }
  const look = async () => {
    const t = ++turn
    try {
      const r = q ? await alire(app).search(q) : { found: 0, crates: (await Promise.all(INDEX.map(async x => (await alire(app).search(x.name, 1)).crates.filter(c => c.name === x.name)))).flat() }
      if (t !== turn) return; hits = r.crates; found = r.found; trouble = null
    } catch (e) { trouble = say(e) }
    loading = false; draw()
  }
  dialog('Add crate', () => {
    list = h('div.cards'); more = h('p.dim.fine', { role: 'status' }); draw(); look()
    return [offline('New crates need a network. Searching works without one.'), h('input', { id: 'crate-q', type: 'text', placeholder: 'Search crates', 'aria-label': 'Search crates', autocomplete: 'off', oninput: e => { q = e.target.value.trim(); clearTimeout(timer); timer = setTimeout(look, 80) }, onkeydown: e => { if (e.key === 'Enter') e.preventDefault() } }), list, more,
      h('p.dim.fine', `Searching stays in this browser. Adding a crate from Alire loads manifests from GitHub, and the sources of the crate and of those it needs from GitHub or gitlab.com. These hosts then see your IP address and which crates you load.`)]
  })
}

/** For the crate list: what to say about a crate next to its name. */
export function crateNote(app, n) {
  const bad = app.compiled.filter(p => p.crate === n && p.severity === 'error').flatMap(p => p.targets); if (bad.length) return { text: `fails on ${[...new Set(bad)].map(t => target(t).short).join(', ')}`, bad: true }
  if (busy === n) return { text: 'loading' }
  if (missing(app).includes(n)) return { text: 'no sources' }
  const by = !app.project.crates.includes(n) && app.project.crates.find(r => planned(app.project, [r]).some(x => x.name === n)); return by ? { text: `for ${by}` } : null
}
/** For its menu. */
export function crateMenu(app, n) {
  const c = loaded(app.project, app.library).find(c => c.name === n), r = planned(app.project).find(r => r.name === n), fails = app.compiled.find(p => p.crate === n), users = app.project.crates.filter(x => x === n || planned(app.project, [x]).some(r => r.name === n)), ask = askedFor(app, users)
  return [fails && { head: fails.msg[0].toUpperCase() + fails.msg.slice(1) }, r && { head: `Version ${r.version}${r.licenses ? `, ${r.licenses}` : ''}` }, c && { head: `Every file has the checksum in ${hostOf(r)}’s list${c.fixed ? '' : ', but this list is for a tag, which its author can move'}` }, ...(c?.notes || []).map(t => ({ head: t })),
    !c && missing(app).includes(n) && { label: `Load sources from ${ask.from}`, note: ask.told, run: () => fetchCrates(app, users) }, r && 'line'].filter(Boolean)
}
/** For "Derived files": the versions a build uses. */
export const planText = app => planned(app.project).map(r => `${r.name} ${r.version}\n   ${r.origin.web}\n   sources ${r.sum}`).join('\n')
