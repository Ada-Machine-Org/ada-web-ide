// SPDX-License-Identifier: AGPL-3.0-or-later
// The runtime menu: a short list to choose from, and a description of each runtime on request, in the same box.
import { h, $, fill, icon, plural } from './dom.js'
import { popover, closeAll } from './overlays.js'
import { unitCase } from './app.js'
import { PROFILES, target, profileLimit, rank } from '../platform/targets.js'
import * as R from '../platform/runtimes.js'

const bytes = n => `${n.toLocaleString('en')} ${n === 1 ? 'byte' : 'bytes'}`, short = l => l.map(x => x.t.short).join(', ')
const code = l => l.map((n, i) => [i > 0 && ', ', h('code', n)])
/** Why the selected targets cannot have it, or false. */
const ruledOut = (app, id) => { const by = app.project.targets.map(target).filter(t => rank(t.max) < rank(id)); return by.length > 0 && `Not on ${by.map(t => `${t.short}${t.why ? `: ${t.why}` : ''}`).join('; ')}.` }

/** Opens the menu. With `about` it opens the description of that runtime, with `at` at one of its statements. */
export function runtimePop(app, facts, { about = null, at = null } = {}) {
  if (about) closeAll()
  const box = h('div'), el = popover($('runtime'), 'Runtime', box); if (!el.isConnected) return       // its button closed it
  let draw = null      // what is shown now, made anew
  const show = (id, at) => { draw = () => fill(box, description(app, facts, id, { show, back: () => list(id) })); el.classList.add('about-rt'); el.setAttribute('aria-label', `About the runtime ${id}`); draw(); el.scrollTop = 0; const row = at && $('rt-is-' + at); if (row) { row.classList.add('here'); if (row.tagName === 'DETAILS') row.open = true; row.focus({ preventScroll: true }); row.scrollIntoView({ block: 'center' }) } else $('rt-back').focus({ preventScroll: true }) }
  const list = from => {
    el.classList.remove('about-rt'); el.setAttribute('aria-label', 'Runtime')
    draw = () => { const lim = profileLimit(app.project.targets); fill(box, h('h2', 'Runtime'), h('div', { role: 'radiogroup', 'aria-label': 'Runtime' }, PROFILES.map((p, i) => { const off = i > lim.max
      return h('div.rt', h('label.opt', { class: off ? 'off' : '' }, h('input', { type: 'radio', name: 'rt', id: 'rt-' + p.id, disabled: off, checked: p.id === app.project.profile, onchange: () => { app.setProfile(p.id); closeAll() } }), h('b', p.name), h('small', p.note), off && h('small.why', ruledOut(app, p.id))),
        h('button', { id: 'rt-details-' + p.id, 'aria-label': `Details of ${p.name}`, onclick: () => show(p.id) }, 'Details')) }))) }
    draw(); (from ? $('rt-details-' + from) : box.querySelector('input:checked') || box.querySelector('input,button')).focus()
  }
  if (about) show(about, at); else list()
  // Targets and runtime can change while it is open: Undo, or another person of the session. What is offered here follows.
  const changed = what => {
    if (!el.isConnected) return app.listeners.delete(changed); if (what !== 'project') return
    const f = el.contains(document.activeElement) && document.activeElement, id = f && (f.id || f.closest('summary')?.parentElement.id), y = el.scrollTop, open = [...box.querySelectorAll('details[open]')].map(d => d.id)
    draw(); for (const d of open) if ($(d)) $(d).open = true
    el.scrollTop = y; const same = id && $(id); if (f) (same && !f.id ? same.querySelector('summary') : same || $('rt-back') || box.querySelector('input:checked,button')).focus({ preventScroll: true })
  }
  app.on(changed)
}

function description(app, facts, id, { show, back }) {
  const { targets, profile } = app.project, { list, other } = R.described(facts, targets, id), off = ruledOut(app, id), current = id === profile
  return [
    h('div.rt-head', h('button.quiet', { id: 'rt-back', onclick: back, 'aria-label': 'Back to the list of runtimes' }, icon('back', 16), 'Runtimes'), h('h2', id), current ? h('span.dim', 'in use') : !off && h('button', { onclick: () => { app.setProfile(id); closeAll() } }, `Use ${id}`)),
    h('p', R.PURPOSE[id]), off && h('p.why', off),
    !list.length && h('p', 'The IDE does not contain this runtime for any board. It only simulates such builds, so it cannot say what works, what is missing and what it costs.'),
    list.length > 0 && other && h('p.why', `Your targets do not have it here. What follows is for the ${list[0].t.name}.`),
    !current && comparison(app, facts, profile, id),
    list.length > 0 && [statements(list, app, facts, id, show), h('h3', 'When a check fails or nobody handles an exception'), perTarget(list, x => h('p', R.failure(x.facts))), offered(list)],
    h('h3', 'On your targets'), targets.map(t => onTarget(facts, t, id)), list.length > 0 && other && onTarget(facts, list[0].t.id, id),
    list.length > 0 && [limits(list), h('p.dim.fine', 'Read from the runtimes in this page. Each statement is tested with a small program that the compiler has to accept or refuse. How programs behave on a board is taken from the source of the runtime.')],
  ]
}
/** One paragraph if it is the same for all, else one for each target. */
function perTarget(list, f) {
  const all = list.map(x => [x, f(x)]), same = all.filter(([, a]) => a.textContent === all[0][1].textContent); if (same.length === all.length) return all[0][1]
  return all.map(([x, a]) => { a.prepend(h('b', `${x.t.short}: `)); return a })
}

function statements(list, app, facts, id, show) {
  const line = s => {
    const yes = list.filter(x => R.works(x.facts, s.id)), no = list.filter(x => !yes.includes(x)), mixed = yes.length > 0 && no.length > 0, up = no.length > 0 && R.higher(facts, no.map(x => x.t.id), id, s.id)
    /** One line for all targets of which the same is to be said. */
    const said = l => {
      const lines = new Map()
      for (const x of l) { const w = R.words(s, x.facts), r = R.works(x.facts, s.id) ? { restrictions: [], missing: [] } : R.reasons(x.facts, s.id), key = JSON.stringify([w, r]); lines.has(key) ? lines.get(key).on.push(x) : lines.set(key, { on: [x], w, r }) }
      return [...lines.values()].map(({ on, w, r }) => h('small', (mixed || lines.size > 1) && h('b', short(on) + ': '), [mixed && (l === yes ? 'yes.' : 'no.'), w, r.missing.length > 0 && ['There is no ', code(r.missing), '.'], r.restrictions.length > 0 && ['Restriction: ', code(r.restrictions), '.']].filter(Boolean).map((x, i) => [i > 0 && ' ', x])))
    }
    return h('li', { id: 'rt-is-' + s.id, tabindex: '-1' }, h('span.rt-mark', { class: mixed ? 'some' : no.length ? 'no' : 'yes' }, mixed ? 'Partly' : no.length ? 'No' : 'Yes'), h('div', s.code ? h('code', s.title) : s.title, said(yes), said(no), up && h('button.link', { onclick: () => show(up, s.id) }, `${up} has it`)))
  }
  const works = R.STATEMENTS.filter(s => list.some(x => R.works(x.facts, s.id)))
  return [h('h3', 'What works'), list.length < app.project.targets.length && list.some(x => app.project.targets.includes(x.t.id)) && h('p.dim', `${short(list)} only.`), h('ul.rt-list', works.map(line)), h('h3', 'What does not'), h('ul.rt-list', R.STATEMENTS.filter(s => !works.includes(s)).map(line))]
}

function comparison(app, facts, from, to) {
  const up = rank(to) > rank(from), title = i => R.statement(i).title, { needed, lost, lacking, instead, unread } = R.needs(app.project, app.library, from, to), l = R.compare(facts, app.project.targets, from, to)
  const named = (say, m) => m.size > 0 && h('p', say, [...m].map(([n, ids], i) => [i > 0 && ', ', h('b', unitCase(n)), ` (${[...ids].map(title).join(', ')})`]), '.'), all = unread.length ? 'the packages that can be read' : 'your packages'
  const row = (t, x) => x.length > 0 && h('div', h('dt', t), h('dd', x))
  return [h('h3', `Compared with ${from}, your current choice`),
    named('Needed by ', needed), named('No longer enough for ', lost), named('Not enough for ', lacking),
    !needed.size && !lost.size && (up || !lacking.size) && h('p', up ? `None of ${all} needs it${instead ? `: ${instead} is enough` : ''}.` : `Enough for all ${all}.`, h('span.dim', ' As far as the source shows before it is compiled.')),
    unread.length > 0 && h('p.why', 'Not looked at because of syntax errors: ', unread.map((n, i) => [i > 0 && ', ', h('b', unitCase(n))]), '.'),
    l.map(({ t, gains, loses, packs, from: a, to: b }) => [app.project.targets.length > 1 && h('h4', t.short), h('dl.rt-facts', row('Gained', gains.map(title).join(', ')), row('Lost', loses.map(title).join(', ')), row('More packages', code(packs.gains)), row('Fewer packages', code(packs.loses)),
      h('div', h('dt', 'Empty program'), h('dd', a.empty.flash === b.empty.flash && a.empty.ram === b.empty.ram ? 'The same size.' : `${bytes(a.empty.flash)} of flash and ${bytes(a.empty.ram)} of RAM now, ${bytes(b.empty.flash)} and ${bytes(b.empty.ram)} then.`)))]),
    l.length < app.project.targets.length && h('p.dim', l.length ? 'For the other targets the IDE does not contain both runtimes.' : 'The IDE does not contain both runtimes for any of your targets, so there is nothing more to compare.')]
}

const offered = list => h('details', { id: 'rt-is-packages', tabindex: '-1' }, h('summary', `Standard packages: ${list.map(x => (list.length > 1 ? `${x.t.short} ` : '') + x.facts.packages.length).join(', ')}`), perTarget(list, x => h('p.rt-names', code(x.facts.packages))))
const limits = list => h('details', { id: 'rt-is-restrictions', tabindex: '-1' }, h('summary', 'Restrictions in force'), perTarget(list, x => h('p.rt-names', x.facts.profile && ['Profile ', h('code', x.facts.profile), ', which includes most of these: '], code(x.facts.restrictions))))

function onTarget(facts, tid, id) {
  const { t, state, facts: f, why } = R.on(facts, tid, id), row = (a, ...b) => h('div', h('dt', a), h('dd', b)), size = s => t.bare ? `${bytes(s.ram)} of RAM, code included` : `${bytes(s.flash)} of flash, ${bytes(s.ram)} of RAM`
  const rows = state === 'none' ? row('Build', `Not possible${why ? `: ${why}` : ''}.`) : state === 'simulated' ? [row('Build', 'Only simulated. The IDE does not contain this runtime for this target.', t.bare && ' Programs without tasks, protected objects and delay statements are built all the same, with light.'), row('Crate', t.runtimes[id], h('span.dim', ' in the files for Alire'))] :
    [row('Build', 'Compiled in this browser.', t.bare && ' Not if a package, such as Board, uses tasks: then it is only simulated.'), row('Crate', `${f.crate} ${f.version}`, t.bare && h('span.dim', `; ${t.runtimes[id]} in the files for Alire`)), row('Licence', Object.entries(f.licences).map(([n, k]) => `${plural(k, 'file')} ${n}`).join(', '), '.'), row('Takes', R.takes(f).join(' ')),
      row('Stack', R.stacks(f)), row('Empty program', size(f.size.empty), '.'), f.size.task && row('With one task', size(f.size.task), '.')]
  return [h('h4', t.name), h('dl.rt-facts', rows)]
}
