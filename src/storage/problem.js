// SPDX-License-Identifier: AGPL-3.0-or-later
/** What a person can do something about. kind: token, rights, missing, limit, offline, moved, away, unreadable, other */
export class StoreProblem extends Error { constructor(kind, message, cause) { super(message, { cause }); this.name = 'StoreProblem'; this.kind = kind } }
/** Text of a file, or null if it is not UTF-8: such a file is left alone. */
export const textOf = bytes => { try { return new TextDecoder('utf-8', { fatal: true }).decode(bytes) } catch { return null } }
/** At most n at a time; results in the order of the list. */
export async function pooled(list, f, n = 6) { const out = []; let i = 0; await Promise.all(Array.from({ length: Math.min(n, list.length) }, async () => { while (i < list.length) { const k = i++; out[k] = await f(list[k]) } })); return out }
