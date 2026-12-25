// SPDX-License-Identifier: AGPL-3.0-or-later
/** File name of a unit, GNAT convention. Children of A, G, I and S get a tilde, because a-, g-, i- and s- are the runtime's. */
export const fileName = (name, part) => name.toLowerCase().replace(/\./g, '-').replace(/^([agis])-/, '$1~') + (part === 'spec' ? '.ads' : '.adb')
export const unitOfFile = f => f.replace(/\.ad[sb]$/, '').replace(/[-~]/g, '.')
