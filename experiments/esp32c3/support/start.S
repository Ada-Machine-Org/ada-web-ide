/* SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception */
/* Start of a program on the ESP32-C3 without a second-stage bootloader: the boot ROM has loaded all of it into RAM and jumps here.
   Registers: ESP32-C3 Technical Reference Manual, chapters 9 (low-power management) and 12 (watchdog timers). */
  .section .text.start,"ax",@progbits
  .globl _start
_start:
  csrci mstatus, 8                    /* no interrupts */
  .option push
  .option norelax
  la   gp, __global_pointer$
  .option pop
  la   sp, __stack_end
  la   t0, trap
  csrw mtvec, t0

  /* The ROM starts watchdogs, so that a program that does not run is noticed. Nobody feeds them here. */
  li   t1, 0x50D83AA1                 /* the key that lifts their write protection */
  li   t0, 0x6001F000                 /* timer group 0 */
  sw   t1, 0x64(t0)
  sw   zero, 0x48(t0)
  sw   zero, 0x64(t0)
  li   t0, 0x60008000                 /* low-power management */
  sw   t1, 0xA8(t0)
  sw   zero, 0x90(t0)
  sw   zero, 0xA8(t0)
  li   t1, 0x8F1D312A                 /* the super watchdog can only be told to feed itself */
  sw   t1, 0xB0(t0)
  lw   t2, 0xAC(t0)
  li   t3, 0x80000000
  or   t2, t2, t3
  sw   t2, 0xAC(t0)
  sw   zero, 0xB0(t0)

  la   t0, __bss_start
  la   t1, __bss_end
1:
  bgeu t0, t1, 2f
  sw   zero, 0(t0)
  addi t0, t0, 4
  j    1b
2:
  call main
  j    __gnat_reset

  /* Also what the runtime calls after an exception: the program stops, and the state stays as it is. */
  .globl __gnat_reset
  .globl __gnat_exit
__gnat_reset:
__gnat_exit:
  j    __gnat_reset

  /* What GNAT.IO and messages of the runtime need: one character to UART0, which the ROM has set to 115200 baud. */
  .section .text.putchar,"ax",@progbits
  .globl putchar
putchar:
  li   t0, 0x60000000
1:
  lbu  t1, 0x1E(t0)                   /* characters that wait to be sent, at most 128 */
  li   t2, 127
  bgtu t1, t2, 1b
  sw   a0, 0(t0)
  ret

  .section .text.trap,"ax",@progbits

  .balign 256                         /* the low byte of mtvec has another meaning */
trap:
  j    trap
