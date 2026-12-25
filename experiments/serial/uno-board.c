// SPDX-License-Identifier: AGPL-3.0-or-later
// An Arduino Uno in simavr, with its bootloader, behind stdin and stdout. uno-board bootloader.hex [flash dump]
// In:  'B' and 4 bytes, low first: the computer's baud rate; 'D' and 1 byte: DTR, 1 = asserted; 'S' and 2 bytes length, then data: bytes on the line
// Out: 'S', 1 byte, for a byte on the line; 'L' for a change of the LED; 'R' for a reset. The time runs like real time.
// If both sides use rates that differ by more than 4 %, bytes arrive damaged, as they would on a board.
// A BME280 is on the I2C pins. The dump holds what is in the flash memory whenever a reset happens and at the end.
#include <fcntl.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>
#include "avr_ioport.h"
#include "avr_twi.h"
#include "avr_uart.h"
#include "sim_avr.h"
#include "sim_hex.h"
#include "sim_io.h"
#include "sim_regbit.h"
#include "bme280_model.h"   // of ada-machine, sim/avr
static avr_t *avr; static uint32_t boot; static const char *dump; static long baud = 115200; static int led = -1, dtr;
static uint8_t in[1 << 16]; static unsigned in_r, in_w; static uint64_t next_in;
static void out(uint8_t kind, int byte) { uint8_t b[2] = {kind, byte}; if (write(1, b, byte < 0 ? 1 : 2) < 0) exit(0); }
static double avr_baud(void) { unsigned ubrr = avr->data[0xc4] | (avr->data[0xc5] & 15) << 8; return avr->frequency / ((avr->data[0xc0] & 2 ? 8.0 : 16.0) * (ubrr + 1)); }
static uint8_t line(uint8_t b) { double r = avr_baud() / baud; return r > 0.96 && r < 1.04 ? b : b ^ 0x5a; }
static void on_byte(avr_irq_t *i, uint32_t v, void *p) { (void)i; (void)p; out('S', line(v)); }
static void on_led(avr_irq_t *i, uint32_t v, void *p) { (void)i; (void)p; if ((int)v != led) { led = v; out('L', -1); } }
static void save(void) { if (!dump) return; FILE *f = fopen(dump, "wb"); fwrite(avr->flash, 1, 32768, f); fclose(f); }
static void press(int external) { save(); avr_reset(avr); if (external) avr->data[0x54] = 2; in_r = in_w = 0; out('R', -1); }   // MCUSR = EXTRF; the fuse BOOTRST starts the bootloader
static uint8_t get(void) { uint8_t b; if (read(0, &b, 1) != 1) { save(); exit(0); } return b; }
static void command(void) {
  switch (get()) {
    case 'B': baud = 0; for (int i = 0; i < 4; i++) baud |= (long)get() << 8 * i; break;
    case 'D': { int on = get(); if (on && !dtr) press(1); dtr = on; break; }                  // the capacitor passes only the edge
    case 'S': { int n = get(); n |= get() << 8; while (n--) in[in_w++ & 0xffff] = get(); break; }
  }
}
// The sensor, wired as in ada-machine's avr_harness.c; so is the correction of simavr, which keeps TWINT when a program clears it.
static bme280_model_t sensor;
static void reply(uint8_t msg, uint8_t addr, uint8_t data) { avr_raise_irq(avr_io_getirq(avr, AVR_IOCTL_TWI_GETIRQ(0), TWI_IRQ_INPUT), avr_twi_irq_msg(msg, addr, data)); }
static void on_twi(avr_irq_t *i, uint32_t value, void *p) {
  (void)i; (void)p; avr_twi_msg_irq_t v; v.u.v = value; uint8_t msg = v.u.twi.msg, addr = v.u.twi.addr;
  if (msg & TWI_COND_STOP) bme280_i2c_stop(&sensor);
  if (msg & TWI_COND_START && bme280_i2c_start(&sensor, addr)) reply(TWI_COND_ACK, addr, 1);
  if (msg & TWI_COND_WRITE) { bme280_i2c_write(&sensor, v.u.twi.data); reply(TWI_COND_ACK, addr, 1); }
  if (msg & TWI_COND_READ) reply(TWI_COND_READ, addr, bme280_i2c_read(&sensor));
}
static void on_twcr(avr_t *a, avr_io_addr_t addr, uint8_t v, void *p) { (void)addr; (void)p; if ((v & 0x84) == 0x84) { avr_regbit_t twint = { .reg = 0xbc, .bit = 7, .mask = 1 }; avr_regbit_clear(a, twint); } }
static double t0; static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(int argc, char **argv) {
  uint32_t size; uint8_t *b = argc > 1 ? read_ihex_file(argv[1], &size, &boot) : NULL; if (!b) return 2;
  dump = argc > 2 ? argv[2] : NULL; avr = avr_make_mcu_by_name("atmega328p"); avr->log = LOG_NONE; avr_init(avr); avr->frequency = 16000000; memset(avr->flash, 0xff, 32768); memcpy(avr->flash + boot, b, size); avr->codeend = avr->flashend; avr->pc = avr->reset_pc = boot;
  uint32_t f = 0; avr_ioctl(avr, AVR_IOCTL_UART_GET_FLAGS('0'), &f); f &= ~(AVR_UART_FLAG_STDIO | AVR_UART_FLAG_POLL_SLEEP); avr_ioctl(avr, AVR_IOCTL_UART_SET_FLAGS('0'), &f);
  avr_irq_register_notify(avr_io_getirq(avr, AVR_IOCTL_UART_GETIRQ('0'), UART_IRQ_OUTPUT), on_byte, NULL); avr_irq_register_notify(avr_io_getirq(avr, AVR_IOCTL_IOPORT_GETIRQ('B'), 5), on_led, NULL);
  bme280_init(&sensor, BME280_GOOD_CHIP_ID); avr_irq_register_notify(avr_io_getirq(avr, AVR_IOCTL_TWI_GETIRQ(0), TWI_IRQ_OUTPUT), on_twi, NULL);
  avr_register_io_write(avr, 0xbc, on_twcr, NULL);
  avr_irq_t *rx = avr_io_getirq(avr, AVR_IOCTL_UART_GETIRQ('0'), UART_IRQ_INPUT); struct pollfd p = {0, POLLIN, 0}; t0 = now(); uint64_t slice = 0, before = 0, cycles = 0;
  for (;;) {
    while (poll(&p, 1, 0) > 0) command();
    for (slice = 0; slice < 16000;) {                                      // 1 ms
      if (in_r != in_w && avr->cycle >= next_in) { avr_raise_irq(rx, line(in[in_r++ & 0xffff])); next_in = avr->cycle + avr->frequency * 10 / baud; }
      before = avr->cycle; uint8_t why = avr->data[0x54]; int s = avr_run(avr); if (s == cpu_Done || s == cpu_Crashed) { fprintf(stderr, "stopped, state %d at %x\n", s, avr->pc); save(); return 1; }
      if (avr->data[0x54] & ~why & 8) avr->data[0x54] |= why;                // MCUSR keeps its other flags when the watchdog resets the chip; simavr clears them
      if (avr->cycle < before) { next_in = 0; before = 0; }              // a reset by the watchdog
      slice += avr->cycle - before;
    }
    cycles += slice; double ahead = cycles / 16e6 - (now() - t0); if (ahead > 0) usleep(ahead * 1e6);
  }
}
