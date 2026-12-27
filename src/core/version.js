// SPDX-License-Identifier: AGPL-3.0-or-later
// Which version this is. tools/site.mjs writes this file anew for a published site; here it stands for the working copy.
/** channel: 'release', 'beta' or 'development'; name: the date, 2026.12.27, or 2026.12.27.2 for the second release of a day; commit: of the source */
export const VERSION = { channel: 'development', name: '', commit: '' }
/** Where files with their checksum in the address are: { path: address, seen from the folder of index.html } */
export const FILES = {}
