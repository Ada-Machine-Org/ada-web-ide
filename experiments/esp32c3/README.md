# Experiment 4: ESP32-C3

Question from [PLAN.md](../../PLAN.md): can the IDE build a program for the ESP32-C3 and upload it from Chrome?

**Result on 2026-12-30: yes, in an emulator, also with tasks and with the embedded runtime. No real board has been tried.** The compiler in the browser builds programs for the bare chip, without ESP-IDF. The IDE's own upload code writes them through the chip's ROM loader, and the boot ROM starts them. The first version, of 2026-12-25, had a small runtime of its own and could not do tasks.

## How it works

- **No second-stage bootloader.** The boot ROM can load a program from the start of the flash into RAM. We give it the whole program instead of a bootloader. The ROM uses part of the RAM while it loads, so code, constants and variables with initial values can have up to 299 KB. Everything together, with stacks and other variables, has 378 KB.
- **Runtimes:** `light_esp32c3`, `light_tasking_esp32c3` and `embedded_esp32c3` of ada-machine, with their start code and linker scripts, compiled by the IDE's compiler ([how](../runtimes/README.md)).
- **Time:** The runtimes with tasks have `Ada.Real_Time`; `light` has no clock, and neither has ada-machine's `esp32c3_hal`. [`data/crates/esp32c3_hal`](../../data/crates/esp32c3_hal) adds `ESP32C3.Clock`, which reads the system timer.
- **Image and upload protocol** are written in Ada (`ada/esp`), from Espressif's documentation. `src/device/esp.js` has only the serial port.
- **Order of writing:** the first sector is erased first and written last, after the rest was compared. If it does not arrive intact, it is erased again. An upload that breaks off before the first sector is written leaves no program that starts half.

## What was tested, and against what

Espressif's QEMU 9.2.2 runs the chip's real boot ROM (`ESP-ROM:esp32c3-api1-20210207`).

| Test | Against | Result |
|---|---|---|
| Blink, built by the native GNAT-LLVM | QEMU | The LED pin changes |
| Our image of that program | Espressif's `esptool elf2image` 5.7 | The same bytes |
| Blink, built by the compiler of the IDE, with each of the three runtimes | QEMU | The LED pin keeps changing, no restart |
| Two Tasks, with `light-tasking` and `embedded` | QEMU | The LED changes every 1000.0 ms |
| [basics](../browser-compiler/src/basics/main.adb): Float, heap, Atomic | QEMU | Results as expected |
| [uart](uart/main.adb): clock and UART0 | QEMU | 100.0 to 100.2 ms instead of 100; the text arrives |
| ada-machine's [tests of its runtimes](../runtimes/README.md#what-was-tested) | QEMU | 47 pass; one is too large for the RAM |
| Upload of Blink and of 60,000 bytes with `src/device/esp.js` | ROM loader in QEMU | Written, compared, Blink started |
| Another chip, a locked chip, damaged data, a cable pulled out, no answer | A pretended board (`test/fake-esp.js`) | Each is said; nothing starts half |
| Buttons and messages | Chromium with the pretended board | Work |

Under QEMU with its trace on, `Delay_Ms (500)` takes 506 to 603 ms, depending on how busy the computer is. `Delay_Ms` adds up waits of 1 ms, and each is too long by up to one reading of the timer, which is slow there. `Delay_Us`, which waits in one piece, is exact. How large this error is on a chip was not measured.

## Not covered

- **A real board.** QEMU has no DTR and RTS lines. A reset there starts QEMU again, with the strapping pins as we expect them to be. So the reset sequences are the least certain part. If they fail, holding BOOT while pressing RESET does the same by hand.
- **Watchdogs.** The runtime switches them off. QEMU does not show whether that works: there a program also runs on without it.
- **Speed.** The runtime sets the processor to 160 MHz. QEMU does not show how fast a program is.
- **Wi-Fi, Bluetooth,** and programs that run from the flash because they do not fit into the RAM.
- **The LED.** Blink switches GPIO8. SuperMini boards have a plain LED there. Espressif's DevKits have an addressable RGB LED, which this does not light.
- The registers for the pins, the UART and the timer were used; those for SPI and the random numbers were not.

## Found in ada-machine

| Finding | How it was found | Handled here by |
|---|---|---|
| `UART_STATUS`: the counts of the receive and the transmit buffer are swapped, so `Is_Tx_Ready` looks at the wrong one | QEMU: five received bytes appear in the low bits | [Patch](esp32c3-uart.patch) |
| `ESP32C3.UART0` assumes 80 MHz. After the ROM the UART runs from the 40 MHz crystal, so the speed would be half | The ROM's own divider for 115,200 baud is 347 3/16 | Patch |
| `ESP32C3.UART0.Enable` leaves the buffers in reset | Read in the source | Patch |
| No clock in `esp32c3_hal` | | `ESP32C3.Clock` |
| `ESP32C3.SPI2` puts its DMA buffers at a fixed address, 0x3FC80000, without telling the linker | Read | **Nothing any more:** with the new runtimes that address is the lower end of a stack, which a transfer could overwrite if the stack were full. The samples do not use it |
| `ESP32C3.GPIO.Configure` does not choose the pin's function, so pins that start with another one (4 to 7, 12 to 17, 20, 21) do not work as GPIO; nor does it enable inputs | Read, not tried | Nothing |
| `ESP32C3.SPI2` neither switches on its clock nor connects its pins | Read, not tried | Nothing |

## What it cost

- **Compiler:** LLVM's RISC-V part adds 1.8 MB to the download of everyone, also of those who only use a Pico (12.1 to 13.9 MB). 
- **Libraries** for the ESP32-C3: 1.7 to 5.9 MB, loaded only when they are needed.
- **Build:** 62 more files of LLVM took 4 minutes with two jobs, linking and shrinking the compiler 3.5 minutes. They were added to an existing build. `../browser-compiler/setup.sh` now includes them, but was not run from start to end.

## Repeat it

```
experiments/native-compiler/setup.sh /path/to/work                    # ada-machine and GNAT-LLVM
experiments/esp32c3/setup.sh /path/to/work                            # QEMU; it needs libslirp
cd experiments/esp32c3; export WORK=/path/to/work QEMU=/path/to/work/qemu-esp/bin/qemu-system-riscv32
node check.mjs ../../compiler out                                     # build four programs with three runtimes in Node, run them in QEMU
node upload.mjs out/esp32c3-blink.bin 30                                      # upload to the ROM loader, then run for 30 s
```
