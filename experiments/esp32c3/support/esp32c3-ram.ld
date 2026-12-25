/* SPDX-License-Identifier: Apache-2.0 WITH LLVM-exception */
/* A program for the ESP32-C3 that the boot ROM loads into RAM as a whole. It takes the place of the second-stage bootloader.
   The same RAM has two addresses: 0x40380000 for instructions, 0x3FC80000 for data. The upper 128 KB belong to the ROM while it loads.
   The first 256 bytes stay free: ESP32C3.SPI2 of esp32c3_hal puts its DMA buffers there, at fixed addresses. */
ENTRY(_start)
MEMORY
{
  iram (rx) : ORIGIN = 0x40380100, LENGTH = 256K - 256
  dram (rw) : ORIGIN = 0x3FC80100, LENGTH = 256K - 256
}
PHDRS { code PT_LOAD FLAGS(5); data PT_LOAD FLAGS(6); }
SECTIONS
{
  .text : { KEEP(*(.text.start)) *(.text .text.*) . = ALIGN(16); } > iram :code
  .data ORIGIN(dram) + SIZEOF(.text) : {          /* behind the code, which is in the same RAM */
    *(.rodata .rodata.* .srodata .srodata.*) . = ALIGN(8);
    __global_pointer$ = . + 0x800;
    *(.sdata .sdata.*) *(.data .data.*) . = ALIGN(16);
  } > dram :data
  .bss (NOLOAD) : { __bss_start = .; *(.sbss .sbss.*) *(.bss .bss.* COMMON) . = ALIGN(16); __bss_end = .; } > dram
  .stack (NOLOAD) : { . = . + 8192; __stack_end = .; } > dram
  __heap_start = .;
  __heap_end = ORIGIN(dram) + LENGTH(dram);
  /DISCARD/ : { *(.eh_frame .eh_frame.* .comment .note.* .riscv.attributes) }
}
