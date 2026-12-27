// SPDX-License-Identifier: AGPL-3.0-or-later
// Dialogs for projects, crates and help. Those for storing are in storing.js.
import { h, keyLabel, plural } from './dom.js'
import { dialog, toast } from './overlays.js'
import { docInfo } from '../platform/project.js'
import { target } from '../platform/targets.js'
import { isIdentifier, KEYWORDS } from '../ada/syntax.js'
import { signature } from '../ada/model.js'
import { named, other } from '../core/edition.js'
import { VERSION } from '../core/version.js'

export const text = (id, label, value, type = 'text') => { const i = h('input', { id, type, autocomplete: 'off', spellcheck: 'false' }); i.value = value; return [i, h('label.field', h('span', label), i)] }
export const cards = (name, list) => h('div.cards', { role: 'radiogroup' }, list.map((c, i) => h('label.card', h('input', { type: 'radio', name, id: `${name}-${i}`, value: c.value, checked: i === 0 }), h('b', c.label), h('small', c.note))))
export const picked = (dlg, name) => dlg.querySelector(`input[name=${name}]:checked`)?.value
/** Where users get the source of the version they are using (AGPL, section 13). */
const SOURCE = 'https://github.com/Ada-Machine-Org/ada-web-ide', source = () => VERSION.commit ? `${SOURCE}/tree/${VERSION.commit}` : SOURCE
/** The page is served by GitHub Pages, so GitHub sees who visits it. */
const PRIVACY = 'https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement'
const PAGES = 'https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection'
export const link = (href, label) => h('a', { href, target: '_blank', rel: 'noopener' }, label)
/** Leaving a project with changes is always the person's decision. */
export function guard(app, go) {
  if (app.session?.refuses('open')) return
  const n = app.changeText(); if (!n) return go()
  dialog('Leave this project?', () => h('p', `In ${app.project.name}, ${n} changed since ${app.storage.kind === 'git' ? 'the last commit' : app.storage.kind === 'disk' ? 'the last save' : 'the start. The project is not stored anywhere yet'}. The draft in this browser is replaced when another project opens.`), [{ label: 'Stay' }, { label: 'Discard changes and continue', primary: true, run: () => { setTimeout(go) } }])
}

/** Two tabs, one draft: asked before this tab writes over what another one wrote. */
export function apart(app, taken) {
  const other = app.draft()?.project?.name
  return dialog('Another tab changed the draft', () => [h('p', `This browser keeps one draft for all tabs of this page. Another tab has written a newer one${other && other !== app.project.name ? `, of the project ${other}` : ''}. Which version should go on?`), h('p', 'The version you do not choose is dropped from the draft. Until you choose, nothing from this tab is saved.')],
    [{ label: 'Open the version of the other tab', run: () => { setTimeout(() => app.takeOther() && taken()) } }, { label: 'Keep the version of this tab', run: () => app.keepMine() }])
}

export const newProject = app => guard(app, () => {
  let dlg; const [name, field] = text('new-name', 'Project name', 'My_Station')
  dlg = dialog('New project', () => [field, cards('template', [
    { value: 'blink', label: 'Blink', note: 'One procedure and the LED. Pico, Uno and ESP32-C3.' },
    { value: 'climate_station', label: 'Climate station', note: 'Sensor over I2C, smoothing, alarm and serial log. Pico and Uno.' },
    { value: 'two_tasks', label: 'Two tasks', note: 'Independent rhythms with tasks. Needs light-tasking, so no Uno.' }]),
  h('p.dim.fine', 'Targets, runtime and crates start with sensible presets. Change them in the top bar at any time.')], [{ label: 'Create project', primary: true, run: fail => {
    const n = name.value.trim(), t = picked(dlg, 'template'), p = isIdentifier(n) && app.sample(t, n)
    if (!p) return fail(KEYWORDS.has(n.toLowerCase()) ? `"${n}" is a reserved word.` : 'Use letters, digits and single underscores, starting with a letter.')
    if (Object.keys(p.docs).some(d => docInfo(d).name === n.toLowerCase())) return fail(`"${n}" is already the name of a package in this template.`)
    app.load(p, { kind: 'browser' }, {}, null); toast(`${n} is ready.`)
  } }])
})

export const keys = groups => dialog('Keyboard shortcuts', () => h('div.keys', groups.map(([g, l]) => [h('h3', g), l.map(c => h('div', h('span', c.title), h('kbd', keyLabel(c.key))))])), [], { wide: true })
/** Which version this is, and the way to the other one */
const version = () => {
  const o = other(), beta = VERSION.channel === 'beta'
  return h('p', { id: 'version' }, h('b', 'Version: '), `${named()}. `, beta && 'It has the newest changes and is less tried than a release. ',
    o && [link(o.url, o.name === 'beta' ? 'Try the beta' : 'Go to the release'), `. The ${o.name} keeps its own draft and settings; to take a project along, store it in a folder or repository.`])
}
export const about = (app, reset) => dialog('What is real here', () => h('div.prose',
  h('a.logo.about-logo', { href: 'https://github.com/Ada-Machine-Org', target: '_blank', rel: 'noopener', title: 'Ada Machine on GitHub' }, h('img', { src: 'assets/logo.png', width: 80, height: 80, alt: 'Ada Machine on GitHub' })),
  version(),
  h('p', h('b', 'Real: '), 'parsing, layout for the current width, name resolution against the Ada Machine package specs, problems per target, navigation, completion and every refactoring. Crates from the Alire index: search, versions that fit together, and the sources of those written in Ada alone. The derived files too: Alire builds images for the Pico and the Uno with them. The CI templates have not run at a hoster yet. The compiler too: GNAT with LLVM, running in this browser, for the Pico (light and light-tasking), the Uno, and the ESP32-C3 as long as the program has no tasks. The images you save are complete programs, and the costs and the machine instructions of each subprogram are read from them; with tasks on the Pico, also whether the stack of each task is large enough. Blink and Two Tasks run on a real Raspberry Pi Pico, Blink also on a real Uno; everything else has only been tried in emulators so far. Upload writes to the Pico over USB and to the Uno and the ESP32-C3 over a serial port. The monitor shows what the Uno reports, and the Pico through a USB-serial adapter. That needs Chrome or Edge. Upload has written Blink to a real Uno. Otherwise upload and monitor have only been tried with emulators and pretended ports yet, not with a real board.'),
  h('p', 'Projects are stored in folders of this computer, in Chrome and Edge, and in repositories on github.com and gitlab.com. Committing has so far been tried only against imitations of these two hosts. Shared sessions connect browsers directly, within one network; so far they have only been tried with several browser windows on one computer.'),
  h('p', h('b', 'Simulated: '), 'builds for the ESP32-C3 with tasks and for the embedded runtime, and readings of the ESP32-C3.'),
  h('p', h('b', 'Privacy: '), 'your source is compiled here and stays in this browser, as does the draft it keeps, until you store the project elsewhere. The browser also keeps a copy of the IDE, so that it opens without a network. The page asks its own server for a newer version when it opens, and then at most every 12 hours unless a try failed. “Offline and storage” in the menu shows what is kept and deletes it. GitHub or GitLab are contacted only when you open or commit something there. They then see your IP address, and commits show your name and e-mail address. An access token is kept in memory until the page is closed. Only in a shared session, which you start or join yourself, the source, settings and CI files of the project go to the people in it, who then also see the name you enter; the host and each guest see each other’s IP address. This site is hosted by GitHub, which logs the IP addresses of visitors: ', link(PRIVACY, 'GitHub’s privacy statement'), ', ', link(PAGES, 'about GitHub Pages'), '. A crate you add from Alire is loaded from GitHub and, if its sources are there, gitlab.com, which then see your IP address and which crate it is; searching stays in this browser.'),
  h('p', 'While you type, the analysis covers names, arguments, literal ranges and runtime limits. Types are checked in full by the compiler, when you press Check, where it covers the board and runtime.'),
  h('p', h('b', 'Licence: '), 'the IDE is free software under the ', link('LICENSE.txt', 'AGPL, version 3 or later'), ', without any warranty. Ada code it generates for your project is under ', link('data/LICENSE.txt', 'Apache 2.0 with LLVM exception'), ', so your firmware is not bound by the AGPL. The compiler is ', link('compiler/README.md', 'under the GPL and other licences'), ', and what it adds to your firmware is under the GCC runtime library exception or licences that only ask for a notice. ', link(source(), 'Source code of this version'), '.'),
  h('p.dim.fine', `Crate specs: ada-machine ${app.library.source.commit}, ${app.library.source.license}. Editor: CodeMirror, `, link('vendor/LICENSE-codemirror.txt', 'MIT'), '. Fonts: Spline Sans, ', link('fonts/LICENSE-spline-sans.txt', 'OFL 1.1'), ', Fira Code, ', link('fonts/LICENSE-fira-code.txt', 'OFL 1.1'), ', and JetBrains Mono, ', link('fonts/LICENSE-jetbrains-mono.txt', 'OFL 1.1'), '.')), [{ label: 'Reset the click dummy', run: reset }, { label: 'Close', primary: true }])
export function pickDevice(t, go) {
  dialog(`Connect ${t.name}`, () => [h('p', t.link.hint), cards('device', [{ value: 'x', label: t.link.device, note: `USB ${t.link.usb}` }]), h('p.dim.fine', `Simulated. In the product this is Chrome's own ${t.link.api} dialog. Chrome asks once per device and remembers devices that report a serial number; others have to be picked again.${t.link.again ? ` ${t.link.again}` : ''}`)], [{ label: 'Connect', primary: true, run: () => { setTimeout(go) } }])
}
/** A part of the IDE that remembers things has stopped: only a reload helps. opening: it happened while the page was opening the draft, see restore() in app.js. */
export function brokenDown(app, e, opening) {
  if (!opening) try { app.save(); app.flush() } catch { /* the views cannot be drawn any more */ }
  return dialog('A part of the IDE broke down', () => [h('p', `The part “${e.module}” cannot go on. ${e.module === 'language' ? 'Until you load the page again, you cannot edit, and much of the IDE does not work' : 'What needs it does not work until you load the page again'}.`),
    h('p', opening ? 'It happened while the page opened your draft. The draft stays in this browser as a copy, and the next time the page begins with a sample project.' : app.session?.guest ? 'Your own draft in this browser is not affected. To come back to the shared project, open its link again.' : app.saved ? 'Your source is saved as a draft in this browser, as it stands in the editor.' : 'Your source could not be saved as a draft. Copy what you need out of the editor first.'),
    !opening && h('p.dim.fine', 'Undo starts anew, and the results of the last build are gone.')], [{ label: 'Not yet' }, { label: 'Load the page again', primary: true, run: () => { try { app.flush() } catch { /* as above */ } location.reload(); return false } }])
}
export function crateSpec(app, c) {
  const an = app.analysis(), units = [...new Set([...an.worlds.values()].flatMap(w => w.units.filter(u => u.crate === c.name)))]
  // The name is there already: the note is for what is more than a package, such as a generic one. A file that cannot be read has no main.
  const note = u => { const s = u.main && signature(u.main); return s && s !== `package ${u.name}` ? s : null }
  return units.map(u => ({ label: u.name, run: () => app.open(`crate:${u.crate}/${u.file}`), note: note(u) }))
}
