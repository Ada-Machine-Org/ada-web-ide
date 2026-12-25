// SPDX-License-Identifier: AGPL-3.0-or-later
// Ada texts to compare the Ada version with the JavaScript one: the samples, any folders named in CORPUS, and random damage to both.
import fs from 'node:fs'
import path from 'node:path'

const library = JSON.parse(fs.readFileSync(new URL('../../data/library.json', import.meta.url)))
export function samples() {
  const out = [], take = (n, o) => { for (const [f, s] of Object.entries(o)) typeof s === 'string' ? out.push([`${n}/${f}`, s]) : take(`${n}/${f}`, s) }
  for (const p of library.projects) { take(p.name, p.src); take(p.name, p.boards) }
  for (const c of library.crates) take(c.name, c.specs)
  return out
}
/** Every different Ada file below the folders of CORPUS, separated by colons. */
export function corpus(dirs = (process.env.CORPUS || '').split(':').filter(Boolean)) {
  const seen = new Set(), out = [], visit = p => {
    const s = fs.statSync(p, { throwIfNoEntry: false }); if (!s) return
    if (s.isDirectory()) { for (const f of fs.readdirSync(p).sort()) visit(path.join(p, f)) } else if (/\.ad[bs]$/.test(p)) { const t = fs.readFileSync(p, 'utf8'); if (!seen.has(t)) { seen.add(t); out.push([p, t]) } }
  }
  dirs.forEach(visit); return out
}
/** Small, repeatable random numbers. */
export function random(seed) { let a = seed >>> 0; return n => { a = a + 0x6d2b79f5 | 0; let t = Math.imul(a ^ a >>> 15, 1 | a); t = t + Math.imul(t ^ t >>> 7, 61 | t) ^ t; return ((t ^ t >>> 14) >>> 0) % n } }

const BITS = [' ', '\n', '\n\n', '\t', '\r\n', ';', '(', ')', '[', ']', ',', '.', "'", '"', '--', '--  ', '-- x := 1;', '--  - item', '-----', ':=', '=>', '..', '**', '<>', '<<', '>>', ':', '|', '@', '&', '-', '+', '/=', '1', '16#FF#', '1.5e-3', '1_0', '_', '#', '$', '\u00a0', '\u2003', '\u2028', '\ufeff', '\v', '\f', '\0',
  'end', 'end;', 'end if;', 'end loop;', 'end record;', 'begin', 'is', 'is\n', 'then', 'loop', 'else', 'elsif', 'or', 'or else', 'and then', 'when', 'when others =>', 'null;', 'null', 'record', 'case', 'if', 'for', 'while', 'declare', 'exception', 'private', 'with', 'with Inline', 'use', 'use type', 'type', 'subtype', 'package', 'package body', 'procedure', 'function', 'return', 'generic', 'new', 'separate', 'separate (A.B)', 'renames', 'task', 'task type', 'task body', 'protected', 'protected body', 'entry', 'accept', 'do', 'select', 'then abort', 'abort', 'terminate', 'delay until', 'raise', 'goto', 'exit when', 'pragma', 'overriding', 'not overriding', 'not', 'in', 'not in', 'of', 'all', 'some', 'range', 'mod', 'abstract', 'access', 'limited', 'at', 'reverse', 'xor',
  'X', 'Größe', 'ΣΑΣ', 'İ', 'tas\u212a', 'é', '😀', "'😀'", "'ä'", '"ä😀"', '--  ä 😀 ≤ →', "'''", "Integer'Last", 'A.B', '"+"', 'L1 : loop', 'X : Integer := 1;', 'procedure P;', 'procedure P is null;', 'function F return T is (1);']
/** The text with a few random changes: something put in, cut out, doubled, moved, or the rest missing. */
export function damage(text, next) {
  let s = text
  for (let n = 1 + next(4); n > 0; n--) {
    const a = next(s.length + 1), b = Math.min(s.length, a + next(next(3) ? 12 : 400))
    switch (next(8)) {
      case 0: case 1: case 2: s = s.slice(0, a) + (next(2) ? ' ' : '') + BITS[next(BITS.length)] + (next(2) ? ' ' : '') + s.slice(a); break
      case 3: case 4: s = s.slice(0, a) + s.slice(b); break
      case 5: s = s.slice(0, a) + s.slice(a, b) + s.slice(a); break
      case 6: s = s.slice(0, a) + BITS[next(BITS.length)] + s.slice(b); break
      default: s = next(2) ? s.slice(0, a) : s.slice(a)
    }
  }
  return s.toWellFormed()
}
/** A run of random pieces, which reaches places that damaged programs do not. */
export const rubble = next => Array.from({ length: 1 + next(40) }, () => BITS[next(BITS.length)]).join(next(2) ? ' ' : '')

const EXPRESSIONS = ['1', 'X', "Integer'Last", '(1 + 2) * 3', '-X ** 2', 'A (1 .. 3)', '(A, B, C)', '(1, 2, 3, 4, 5, 6, 7, 8)', '(X => 1, Longer => 2, others => <>)', '(if A then B elsif C then D else E)', '(case X is when 1 | 2 => A, when others => B)', '(for all I in 1 .. 3 => P (I))', '(for some X of L => X = 1)', '[for I in 1 .. 3 => I * I]', '[1, 2]', 'A and then B or else not C', 'X not in 1 .. 3 | 5', 'X in T', 'F (A, B => C).D (1)', '(declare X : constant Integer := 1; begin X)', 'new T\'(1)', '"text ä 😀"', "'😀'", "'ß'", 'Größe_1', '@ + 1', 'A & B & "c"', 'Machine.GPIO.Generic_Digital_In.Level_Type\'Value (Some_Long_Function_Name (Argument_One, Argument_Two))', '(raise Program_Error with "no")', 'A mod B rem C', 'abs X', '(T with X => 1)', '<>']
const REMARKS = ['--  short', '--  a longer remark that has to wrap when the window is narrow, with 1. a number and - a dash, ä ≤ 😀', '-- X := 1;', '--  - item', '--   indented', '--!', '--', '--------', '--  1. one', '--  (a) two ----', '-- begin  -- code']
const STATEMENTS = ['null;', 'X := Y;', 'Put ("x");', 'if A then null; elsif B then null; else null; end if;', 'case X is when 1 => null; when others => null; end case;', 'for I in reverse 1 .. 3 loop null; end loop;', 'L : while A loop exit L when B; end loop L;', 'declare X, Y : Integer := 1; Zz : T; begin null; exception when E : others => raise; end;', 'return X : T do null; end return;', 'accept E (X : in out T) do null; end E;', 'select accept E; or when A => delay 1.0; else null; end select;', 'select delay until T; then abort null; end select;', '<<L>> goto L;', 'raise E with "x";', 'delay until Clock + Seconds (1);', 'pragma Assert (X, "y");', 'loop null; end loop;']
const DECLARATIONS = ['X, Y : aliased constant Integer := 1;', 'type T is range 1 .. 10 with Size => 8, Volatile;', 'type T is record A : Integer; Bb, C : T (1 .. 3) := (others => 0); case D is when 1 => E : F; when others => null; end case; end record with Pack;', 'type T is array (Positive range <>, A range 1 .. 2) of aliased Integer;', 'type T is (A, B, \'c\');', 'type T is new P.Q with private;', 'subtype S is Integer range 1 .. 2;', 'procedure P (A : Integer; Longer : in out T := 1) with Pre => A > 1, Inline;', 'function F (A : Integer) return T is (A + 1) with Post => F\'Result > 1;', 'function "+" (L, R : T) return T renames Machine."+";', 'package P is new Machine.GPIO.Generic_Digital_In (A, B => C);', 'package P renames Q.R;', 'overriding procedure P is null;', 'not overriding function F return access T is abstract;', 'use type A.B, C.D;', 'for T use record at mod 4; A at 0 range 0 .. 7; end record;', "for T'Size use 8;", 'task type T (X : Integer) with Priority => 1 is entry E (1 .. 2) (A : B); end T;', 'protected P is procedure Q; private X : Integer; end P;', 'generic type T is (<>); with function F (X : T) return T is <>; X : Integer; package G is end G;', 'E : exception;', 'X : T renames Y (1);', 'A : access procedure (X : Integer);', 'N : constant := 16#FF#;']
/** The text with changes that mostly leave it Ada: other white space, expressions, names, remarks, statements and declarations. */
export function vary(text, next) {
  const parts = text.split(/(--[^\n]*|"[^"\n]*"|\s+|;)/), pick = l => l[next(l.length)], often = 5 + next(60)
  return parts.map((p, i) => {
    if (next(often) || !p) return p
    if (/^\s+$/.test(p)) return pick([' ', '\n', '\n\n', '   \n\n\n      ', '\t', ' \r\n', `  ${pick(REMARKS)}\n`, `\n${' '.repeat(next(20))}${pick(REMARKS)}\n${next(2) ? '\n' : ''}`, `\n${pick(REMARKS)}\n${pick(REMARKS)}\n`])
    if (p === ';') return pick([`; ${pick(STATEMENTS)}`, `;\n${pick(DECLARATIONS)}\n`, `;  ${pick(REMARKS)}\n`, `;\n\n${pick(STATEMENTS)}`])
    if (/^\d+$/.test(p)) return pick(EXPRESSIONS)
    if (/^[a-z]+$/i.test(p) && !next(3)) return next(2) ? p.toUpperCase() : pick(EXPRESSIONS)
    return p
  }).join('')
}
