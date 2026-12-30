// SPDX-License-Identifier: AGPL-3.0-or-later
// The files that other tools need, derived from a project by the Ada module in ada/delivery: Alire crates, project files, a build script, CI.
// The CI files a project has are in project.ci, { path: text }. Whoever reads a project from a folder or repository puts their text there;
// a file that a person changed, or that never came from here, is then passed on as it is.
import { load } from '../core/ada.js'
import { INDEX, target } from './targets.js'
import { planned } from './alire.js'
import { docInfo, fileName } from './project.js'

const facts = p => ({
  name: p.name, profile: p.profile, docs: Object.keys(p.docs), ci: p.ci || {}, folder: p.folder || '', lock: planned(p),
  targets: p.targets.map(id => { const t = target(id); return { id, name: t.name, hal: t.hal, compiler: t.alire?.compiler || '', runtime: t.alire?.runtimes[p.profile] || '' } }),
  crates: p.crates.map(name => { const c = INDEX.find(x => x.name === name); return { name, version: planned(p, [name]).find(r => r.name === name)?.version || c?.version || '', only: c?.only || null } }),
})
/** -> { files: { path: text }, edited: [paths of the CI files that were changed by hand], other: { path of a CI file that builds a project in another folder: that folder }, crate } */
export const derive = async project => (await load('delivery')).call('derive', facts(project))
/** Everything to store next to the sources: { path: text }. */
export const derivedFiles = async project => (await derive(project)).files
/** The same for the storage: CI files belong to the top of the repository, which a leading "/" says. The plan of the crates always follows the project. */
export const storedFiles = async project => Object.fromEntries(Object.entries(await derivedFiles(project)).map(([path, text]) => [project.ci?.[path] ? '/' + path : path, path === LOCK ? { text, always: true } : text]))
/** The name of the project's crate. Several names of projects may lead to it. */
export const crateOf = async project => (await derive(project)).crate
/** The sources, by the paths that the derived files expect: { path: text }. */
export const sourceFiles = p => Object.fromEntries(Object.entries(p.docs).map(([id, text]) => { const i = docInfo(id); return [(i.board ? `boards/${i.board}/` : 'src/') + fileName(i.name, i.part), text] }).sort(([a], [b]) => a < b ? -1 : 1))
/** The file with the releases of crates from Alire, and reading one that anybody may have written -> releases */
export const LOCK = 'ada-machine.lock'
export const readLock = async text => text ? (await load('delivery')).call('lock', text) : []
/** [{ id, name, path }] */
export const hosters = async () => (await load('delivery')).call('hosters')
/** The CI file for one hoster -> { path, text } */
export const ciFile = async (project, hoster) => (await load('delivery')).call('ci', { project: facts(project), hoster })
/** A project as one .zip file, bytes. */
export const zip = async (folder, files) => (await load('delivery')).exchange('zip', { folder, files }).data
