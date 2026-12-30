// SPDX-License-Identifier: AGPL-3.0-or-later
// What the project looks like outside the IDE: its derived files, and CI templates among them.
import { h, fill } from './dom.js'
import { dialog, toast } from './overlays.js'
import { cards, picked } from './dialogs.js'
import { ciFile, derive, hosters, sourceFiles, zip } from '../platform/delivery.js'
import { target } from '../platform/targets.js'
import { hostOf, planned } from '../platform/alire.js'
import { planText } from './crates.js'

const save = (name, data) => { const a = h('a', { href: URL.createObjectURL(new Blob([data], { type: 'application/octet-stream' })), download: name }); a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 10000) }
const copy = async (path, text) => { try { await navigator.clipboard.writeText(text); toast(`${path} copied.`) } catch { toast('The browser did not allow copying. Select the text and press Ctrl+C, or download the file.', 'error') } }
const lost = e => { console.warn(e); return `The derived files could not be made: ${e.message} Check the connection and try again.` }
/** ci: { path: text }, see src/platform/delivery.js */
const setCI = (app, ci) => { app.project.ci = ci; app.save(); app.emit('project') }

const place = folder => folder ? `the folder ${folder}` : 'the top folder'
/** One repository, one file at this place: the project of another folder loses its CI only if the person says so. */
const other = (path, folder, what, run) => dialog('CI of another project', () => [h('p', `${path} builds the project in ${place(folder)}, and a repository has only one such file.`), h('p', `${what} That project is not built by CI any more then.`)], [{ label: 'Leave it' }, { label: what.replace(/ .*/, ''), run }])

export function derived(app) {
  document.querySelectorAll('dialog[open]').forEach(d => d.close())
  const p = app.canonicalProject(), sources = sourceFiles(p), list = h('div.files', h('p.dim', 'One moment…')), bare = p.targets.map(target).filter(t => !t.alire).map(t => t.short)
  let foreign = {}; const remove = path => { if (app.session?.refuses('settings')) return; if (path in foreign) return other(path, foreign[path], 'Remove the file?', () => { setTimeout(() => drop(path)) }); drop(path) }
  const drop = path => { const was = app.project.ci, { [path]: _, ...rest } = was; setCI(app, rest); derived(app); toast(`${path} is no longer part of the project.`, '', { label: 'Undo', run: () => { setCI(app, was); derived(app) } }) }
  const file = ([path, text], i, edited) => { const ci = !!p.ci?.[path], shown = path.split('/').pop()
    return h('details.file', { open: i === 0 }, h('summary', h('b', path), path in foreign ? h('span.dim', ` builds the project in ${place(foreign[path])}, not this one`) : edited.includes(path) && h('span.dim', ' edited by hand, so the IDE leaves it alone')),
      h('div.acts', h('button', { type: 'button', 'aria-label': `Copy ${path}`, onclick: () => copy(path, text) }, 'Copy'), h('button', { type: 'button', 'aria-label': `Download ${path}`, onclick: () => save(shown, text) }, 'Download'), ci && h('button', { type: 'button', 'aria-label': `Remove ${path}`, onclick: () => remove(path) }, 'Remove from project')),
      h('div.pre', { tabindex: 0, role: 'region', 'aria-label': path }, text)) }
  const ready = derive(p).then(({ files, edited, other }) => { foreign = other; fill(list, Object.entries(files).map((f, i) => file(f, i, edited)), h('details.file', h('summary', h('b', 'Your packages'), h('span.dim', ' and where they are stored')), h('div.pre', { tabindex: 0 }, Object.keys(sources).join('\n')))); return files })
  ready.catch(e => fill(list, h('p.bad', { role: 'alert' }, lost(e))))
  dialog('Derived files', () => [
    h('p', 'You work on packages. These files follow from them and from targets, runtime and crates, so that Alire and CI can build the project too: ', h('code', 'sh ada-machine.sh'), '.'),
    h('p.dim.fine', `One shared crate, plus one for each target, because Alire cannot make a dependency depend on the board. They name the compilers and runtimes of Alire, which are based on GCC, so their images are not those of this page.${bare.length ? ` For the ${bare.join(', ')} they only check the sources: there is no image.` : ''}`), list,
    p.lock && planText(app) && h('details.file', h('summary', h('b', 'Crates from Alire')), h('div.pre', { tabindex: 0 }, planText(app)), h('p.dim.fine', 'These versions stay until you add or remove crates. Each file was checked against the checksum in the list of files of its host. Not checked: the crates’ manifests, that the list belongs to the commit, and the checksum of an archive that the index names.'))],
  [{ label: 'Add CI template…', run: () => { setTimeout(() => addCI(app)) } }, { label: 'Download project as .zip', primary: true, run: async fail => { try { const files = await ready, name = p.name.toLowerCase(); save(`${name}.zip`, await zip(name, { ...sources, ...files })) } catch (e) { return fail(lost(e)) } return false } }], { wide: true })
}

const HOSTS = [[/(^|\.)github\.com$/, 'github'], [/gitlab/, 'gitlab'], [/^codeberg\.org$|forgejo/, 'forgejo'], [/gitea/, 'gitea']]
export async function addCI(app) {
  if (app.session?.refuses('settings')) return
  const p = app.canonicalProject(); let all, edited, foreign
  try { [all, { edited, other: foreign }] = await Promise.all([hosters(), derive(p)]) } catch (e) { return toast(lost(e), 'error') }
  const host = app.storage.kind === 'git' ? new URL(app.storage.repo).hostname : '', guess = HOSTS.find(([re]) => re.test(host))?.[1], order = [...all].sort((a, b) => (b.id === guess) - (a.id === guess))
  const note = x => [x.path, ['forgejo', 'gitea'].includes(x.id) && 'The runner’s label may have to be changed.', x.path in foreign ? `Already here for the project in ${place(foreign[x.path])}.` : edited.includes(x.path) ? 'Already here and edited by hand: adding it again replaces your version.' : p.ci?.[x.path] && 'Already in this project.'].filter(Boolean).join(' – ')
  const dlg = dialog('Add CI template', () => [
    h('p', 'With every push, the hoster of your repository builds the project for each target, keeps the images and runs GNATprove.'),
    cards('hoster', order.map(x => ({ value: x.id, label: x.name, note: note(x) }))),
    h('p.fine', 'CI logs show the names of commit authors, which are personal data, to everyone who can read the repository.'),
    h('p.dim.fine', `The jobs may only read this repository and need no access token. They download Alire, compilers and crates from GitHub${planned(app.project).some(r => hostOf(r) === 'gitlab.com') ? ', and crates from gitlab.com' : ''}. The IDE updates the file when targets, runtime or name change, until you edit it by hand. Its build steps were tried on a Linux computer, the templates themselves not yet at a hoster.`)],
  [{ label: 'Cancel' }, { label: 'Add', primary: true, run: async fail => {
    const x = all.find(y => y.id === picked(dlg, 'hoster')), was = app.project.ci || {}
    try {
      const f = await ciFile(p, x.id), taken = f.path in foreign, add = () => { setCI(app, { ...was, [f.path]: f.text }); toast(`${f.path} added. It is among the derived files.`, '', taken || edited.includes(f.path) ? { label: 'Undo', run: () => setCI(app, was) } : { label: 'Show', run: () => derived(app) }) }
      if (taken) setTimeout(() => other(f.path, foreign[f.path], 'Replace the file with one for this project?', add)); else add()
    } catch (e) { return fail(lost(e)) }
  } }])
}
