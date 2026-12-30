// SPDX-License-Identifier: AGPL-3.0-or-later
// Measures in simavr how deep the stack gets below each subprogram. Programs that run simavr are compiled with -Davr_run=measured_run.
// STARTS: file with the addresses of the subprograms, one per line. RESULT: file for "address deepest calls". The return address counts.
#include <stdio.h>
#include <stdlib.h>
#include "sim_avr.h"
#undef avr_run
#define PLACES 65536
#define FRAMES 4096
static unsigned char start[PLACES]; static int deepest[PLACES], calls[PLACES], n = -1;
// lock: the interrupt this frame belongs to started here; it is not part of what it interrupted
static struct { unsigned at, back; int sp, low, interrupt; } f[FRAMES];
static void pop(void) { int d = f[n].sp - f[n].low; if (d > deepest[f[n].at]) deepest[f[n].at] = d; calls[f[n].at]++; if (n > 0 && !f[n].interrupt && f[n].low < f[n - 1].low) f[n - 1].low = f[n].low; n--; }
static void result(void) { while (n >= 0) pop(); FILE *o = fopen(getenv("RESULT"), "w"); for (int i = 0; i < PLACES; i++) if (calls[i]) fprintf(o, "%d %d %d\n", i, deepest[i], calls[i]); fclose(o); }
static int sp_of(avr_t *a) { return a->data[R_SPL] | a->data[R_SPH] << 8; }
int measured_run(avr_t *a) {
  static int ready;
  if (!ready) { ready = 1; FILE *i = fopen(getenv("STARTS"), "r"); int x; while (fscanf(i, "%d", &x) == 1) start[x] = 1; fclose(i); atexit(result); }
  unsigned pc = a->pc, op = a->flash[pc] | a->flash[pc + 1] << 8; int sp = sp_of(a), s = avr_run(a); unsigned now = a->pc; int sq = sp_of(a);
  int len = (op & 0xfe0c) == 0x940c || (op & 0xfc0f) == 0x9000 ? 4 : 2, call = ((op & 0xf000) == 0xd000 || (op & 0xfe0e) == 0x940e || op == 0x9509) && now != pc + len, ret = op == 0x9508 || op == 0x9518;
  // simavr takes an interrupt at the end of an instruction: the program is at a vector then
  int irq = now < 0x68 && now % 4 == 0 && now && (ret ? sq == sp : sq < sp) && !(call && sq == sp - 2);
  unsigned back = (a->data[sq + 1] << 8 | a->data[sq + 2]) * 2;
  // The instruction before it may have been a return or a call: that comes first.
  if (irq && ret) while (n >= 0 && f[n].back == back && sq + 2 >= f[n].sp) pop();
  if (irq && call && back < PLACES && start[back] && n + 1 < FRAMES) { n++; f[n].at = back; f[n].back = (a->data[sq + 3] << 8 | a->data[sq + 4]) * 2; f[n].sp = sq + 4; f[n].low = sq + 2; f[n].interrupt = 0; }
  if (irq) { if (n + 1 < FRAMES) { n++; f[n].at = now; f[n].back = back; f[n].sp = sq + 2; f[n].low = sq; f[n].interrupt = 1; } return s; }
  if (ret) while (n >= 0 && f[n].back == now && sq >= f[n].sp) pop();
  if (start[now] && (call || (now != pc + len && !ret)) && !(n >= 0 && !call && f[n].at == now) && n + 1 < FRAMES) { n++; f[n].at = now; f[n].back = call ? back : n > 0 ? f[n - 1].back : 0; f[n].sp = call ? sq + 2 : n > 0 ? f[n - 1].sp : sq; f[n].low = sq; f[n].interrupt = 0; }
  // Between the two writes to the stack pointer its value means nothing.
  if (n >= 0 && sq < f[n].low && (op & 0xf800) != 0xb800) f[n].low = sq;
  return s;
}
