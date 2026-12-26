// SPDX-License-Identifier: AGPL-3.0-or-later
// Counts how often the Uno's LED (PB5) changes, and says how long it stays on the first time. uno-led image.elf seconds
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "avr_ioport.h"
#include "sim_avr.h"
#include "sim_elf.h"
static int changes, last = -1; static avr_t *mcu; static avr_cycle_count_t since; static double on = -1;
static void on_led(avr_irq_t *irq, uint32_t v, void *p) { (void)irq; (void)p; if ((int)v != last) { if (last == 1 && on < 0) on = (mcu->cycle - since) / 16e3; changes++; last = (int)v; since = mcu->cycle; } }
int main(int argc, char **argv) {
  elf_firmware_t f = {{0}};
  if (argc < 3 || elf_read_firmware(argv[1], &f)) return 2;
  strcpy(f.mmcu, "atmega328p"); f.frequency = 16000000;
  avr_t *a = mcu = avr_make_mcu_by_name(f.mmcu); avr_init(a); avr_load_firmware(a, &f);
  avr_irq_register_notify(avr_io_getirq(a, AVR_IOCTL_IOPORT_GETIRQ('B'), 5), on_led, NULL);
  while (a->cycle < atof(argv[2]) * 16e6) { int s = avr_run(a); if (s == cpu_Done || s == cpu_Crashed) { fprintf(stderr, "stopped, state %d\n", s); return 1; } }
  printf("%d LED changes\n", changes); if (on >= 0) printf("on for %.1f ms\n", on); return 0;
}
