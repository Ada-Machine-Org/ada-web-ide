// SPDX-License-Identifier: AGPL-3.0-or-later
// The release and the beta share one address on the web, and so one storage in the browser. Each keeps its own things there:
// a draft that the beta has changed might be one the release cannot read.
import { VERSION } from './version.js'

const ROOT = new URL('../../', import.meta.url)
/** Decided by the address, not by the version: without a release, the start page shows the newest state too, and has to keep its drafts later. */
export const APART = ROOT.pathname.endsWith('/beta/')
/** What the names of everything the page keeps in the browser begin with */
export const SPACE = APART ? 'ada-web-ide-beta' : 'ada-web-ide'
/** For people: "2026.12.27", "Beta 2026.12.27 (1a2b3c4)" or "Development version" */
export const named = (v = VERSION) => v.channel === 'release' ? v.name : v.channel === 'beta' ? `Beta ${v.name} (${v.commit.slice(0, 7)})` : 'Development version'
/** Where the other one is, as seen from this page: { name, url }, or null if there is none */
export const other = (v = VERSION, apart = APART) => apart ? { name: 'release', url: new URL('../', ROOT).href } : v.channel === 'release' ? { name: 'beta', url: new URL('beta/', ROOT).href } : null
