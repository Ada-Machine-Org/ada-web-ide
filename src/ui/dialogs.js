// SPDX-License-Identifier: AGPL-3.0-or-later
// Dialogs for projects, crates and help. Those for storing are in storing.js.
import { h, keyLabel, plural, keepFocus } from './dom.js'
import { dialog, toast } from './overlays.js'
import { docInfo, manifest, boardManifest, fileName } from '../platform/project.js'
import { INDEX, target } from '../platform/targets.js'
import { isIdentifier, KEYWORDS } from '../ada/syntax.js'
import { signature } from '../ada/model.js'

export const text = (id, label, value, type = 'text') => { const i = h('input', { id, type, autocomplete: 'off', spellcheck: 'false' }); i.value = value; return [i, h('label.field', h('span', label), i)] }
export const cards = (name, list) => h('div.cards', { role: 'radiogroup' }, list.map((c, i) => h('label.card', h('input', { type: 'radio', name, id: `${name}-${i}`, value: c.value, checked: i === 0 }), h('b', c.label), h('small', c.note))))
export const picked = (dlg, name) => dlg.querySelector(`input[name=${name}]:checked`)?.value
/** Where users get the source of the version they are using (AGPL, section 13). */
const SOURCE = 'https://github.com/Ada-Machine-Org/ada-web-ide'
/** The page is served by GitHub Pages, so GitHub sees who visits it. */
const PRIVACY = 'https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement'
const PAGES = 'https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection'
export const link = (href, label) => h('a', { href, target: '_blank', rel: 'noopener' }, label)
/** Leaving a project with changes is always the person's decision. */
export function guard(app, go) {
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

export function addCrate(app) {
  let q = '', list
  const all = () => [...app.library.crates.filter(c => !/^machine|_hal$/.test(c.name)).map(c => ({ ...c, version: 'Ada Machine', real: true })), ...INDEX]
  const draw = () => keepFocus(list, () => list.replaceChildren(...all().filter(c => !q || (c.name + ' ' + c.description).toLowerCase().includes(q)).map(c => {
    const has = app.project.crates.includes(c.name), no = c.only && app.project.targets.filter(t => !c.only.includes(t))
    return h('div.card.act', h('b', c.name, ' ', h('span.dim', c.version)), h('small', c.description, c.license ? `. ${c.license}` : '', no?.length ? `. Not for ${no.map(t => target(t).short).join(', ')}: ${c.why}.` : ''), h('button', { type: 'button', disabled: has || !!no?.length, onclick: () => { app.setCrates([...app.project.crates, c.name]); draw(); toast(c.real ? `${c.name} added. Write "with" and it completes.` : `${c.name} added. Its sources are not loaded here, so its names are accepted unchecked.`) } }, has ? 'Added' : 'Add'))
  })), document.getElementById('crate-q'))
  dialog('Add crate', () => { list = h('div.cards'); draw(); return [h('input', { id: 'crate-q', type: 'search', placeholder: 'Search crates', 'aria-label': 'Search crates', oninput: e => { q = e.target.value.trim().toLowerCase(); draw() } }), list, h('p.dim.fine', 'A small excerpt of the Alire index. Sources of these crates are not loaded in the click dummy, so names from them are accepted unchecked.')] })
}
export const derived = app => dialog('Derived files', () => {
  const files = Object.keys(app.project.docs).map(d => { const i = docInfo(d); return (i.board ? `boards/${i.board}/` : 'src/') + fileName(i.name, i.part) }).sort()
  return [h('p.dim', 'You work on packages. These files are written for Git, Alire and other tools.'), h('div.pre', { tabindex: 0 }, files.join('\n')), h('p', 'One shared crate, plus one small crate per target: Alire cannot make a dependency depend on the board.'), h('b', 'alire.toml'), h('div.pre', { tabindex: 0 }, manifest(app.project)),
    app.project.targets.map(t => [h('b', `boards/${t}/alire.toml`), h('div.pre', { tabindex: 0 }, boardManifest(app.project, t))]),
    h('p.dim.fine', 'A sketch: written by the dummy, not yet run through alr. The project files (.gpr) with switches and linker scripts are missing.')]
}, [], { wide: true })
export const keys = groups => dialog('Keyboard shortcuts', () => h('div.keys', groups.map(([g, l]) => [h('h3', g), l.map(c => h('div', h('span', c.title), h('kbd', keyLabel(c.key))))])), [], { wide: true })
export const about = (app, reset) => dialog('What is real here', () => h('div.prose',
  h('a.logo.about-logo', { href: 'https://github.com/Ada-Machine-Org', target: '_blank', rel: 'noopener', title: 'Ada Machine on GitHub' }, h('img', { src: 'assets/logo.png', width: 80, height: 80, alt: 'Ada Machine on GitHub' })),
  h('p', h('b', 'Real: '), 'parsing, layout for the current width, name resolution against the Ada Machine package specs, problems per target, navigation, completion and every refactoring. The compiler too: GNAT with LLVM, running in this browser, for the Pico (light and light-tasking), the Uno, and the ESP32-C3 as long as the program has no tasks. The images you save are complete programs, and the costs of each subprogram are read from them, but not for the ESP32-C3 yet. Blink and Two Tasks run on a real Raspberry Pi Pico, Blink also on a real Uno; everything else has only been tried in emulators so far. Upload writes to the Pico over USB and to the Uno and the ESP32-C3 over a serial port. The monitor shows what the Uno reports, and the Pico through a USB-serial adapter. That needs Chrome or Edge. Upload has written Blink to a real Uno. Otherwise upload and monitor have only been tried with emulators and pretended ports yet, not with a real board.'),
  h('p', 'Projects are stored in folders of this computer, in Chrome and Edge, and in repositories on github.com and gitlab.com. Committing has so far been tried only against imitations of these two hosts.'),
  h('p', h('b', 'Simulated: '), 'builds for the ESP32-C3 with tasks and for the embedded runtime, and readings of the ESP32-C3.'),
  h('p', h('b', 'Privacy: '), 'your source is compiled here and stays in this browser, as does the draft it keeps, until you store the project elsewhere. GitHub or GitLab are contacted only when you open or commit something there. They then see your IP address, and commits show your name and e-mail address. An access token is kept in memory until the page is closed. This site is hosted by GitHub, which logs the IP addresses of visitors: ', link(PRIVACY, 'GitHub’s privacy statement'), ', ', link(PAGES, 'about GitHub Pages'), '.'),
  h('p', 'While you type, the analysis covers names, arguments, literal ranges and runtime limits. Types are checked in full by the compiler, when you press Check, where it covers the board and runtime.'),
  h('p', h('b', 'Licence: '), 'the IDE is free software under the ', link('LICENSE.txt', 'AGPL, version 3 or later'), ', without any warranty. Ada code it generates for your project is under ', link('data/LICENSE.txt', 'Apache 2.0 with LLVM exception'), ', so your firmware is not bound by the AGPL. The compiler is ', link('compiler/README.md', 'under the GPL and other licences'), ', and what it adds to your firmware is under the GCC runtime library exception or licences that only ask for a notice. ', link(SOURCE, 'Source code'), '.'),
  h('p.dim.fine', `Crate specs: ada-machine ${app.library.source.commit}, ${app.library.source.license}. Editor: CodeMirror, `, link('vendor/LICENSE-codemirror.txt', 'MIT'), '. Fonts: Spline Sans, ', link('fonts/LICENSE-spline-sans.txt', 'OFL 1.1'), ', Fira Code, ', link('fonts/LICENSE-fira-code.txt', 'OFL 1.1'), ', and JetBrains Mono, ', link('fonts/LICENSE-jetbrains-mono.txt', 'OFL 1.1'), '.')), [{ label: 'Reset the click dummy', run: reset }, { label: 'Close', primary: true }])
export function pickDevice(t, go) {
  dialog(`Connect ${t.name}`, () => [h('p', t.link.hint), cards('device', [{ value: 'x', label: t.link.device, note: `USB ${t.link.usb}` }]), h('p.dim.fine', `Simulated. In the product this is Chrome's own ${t.link.api} dialog. Chrome asks once per device and remembers devices that report a serial number; others have to be picked again.${t.link.again ? ` ${t.link.again}` : ''}`)], [{ label: 'Connect', primary: true, run: () => { setTimeout(go) } }])
}
export function crateSpec(app, c) {
  const an = app.analysis(), units = [...new Set([...an.worlds.values()].flatMap(w => w.units.filter(u => u.crate === c.name)))]
  return units.map(u => ({ label: u.name, run: () => app.open(`crate:${u.crate}/${u.file}`), note: u.main ? null : signature(u.main) }))
}
