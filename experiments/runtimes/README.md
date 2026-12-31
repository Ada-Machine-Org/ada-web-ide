# Experiment 6: the runtimes of ada-machine

Question: can the compiler in the browser use the runtimes that ada-machine develops on its [branch `rts`](https://github.com/Ada-Machine-Org/ada-machine/tree/rts/runtimes)?

**Result on 2026-12-31: yes, in emulators.** ada-machine has run its own images of an earlier state of these runtimes (`adbf57d`) [on a real Pico, and those of `light` on an Uno](https://github.com/Ada-Machine-Org/ada-machine/blob/f7644bc16d7c7c4b6431da19d472782d5e3ba95c/runtimes/docs/STATUS.md#on-boards); what the IDE builds with them has not run on a board yet, and nothing has on an ESP32-C3. They replace the runtimes from the Alire index and from GNAT-FSF-builds, and with them come tasks on the ESP32-C3 and the embedded runtime on the Pico and the ESP32-C3. Before, the IDE only simulated these.

## The libraries of the IDE

| Library | Runtime | Download, MB | Blink: flash or image / RAM | Two Tasks |
|---|---|---|---|---|
| `pico` | `light_rp2040` | 1.4 | 4,800 / 5,232 | |
| `pico-tasking` | `light_tasking_rp2040` | 1.7 | | 11,888 / 14,384 |
| `pico-embedded` | `embedded_rp2040` | 5.3 | | |
| `uno` | `light_avr` | 1.2 | 628 / 219 | |
| `esp32c3` | `light_esp32c3` | 1.8 | 3,104 / 8,160 | |
| `esp32c3-tasking` | `light_tasking_esp32c3` | 2.1 | 5,504 / 10,576 | 12,176 / 26,656 |
| `esp32c3-embedded` | `embedded_esp32c3` | 6.0 | 42,304 / 68,480 | 46,160 / 82,288 |

Bytes. An ESP32-C3 program is loaded into the RAM, so its code counts there too. RAM includes the stack of the main program, 4 KB or 8 KB, except on the Uno, and the buffer of the console.

**What is different for a program**

- **Checks are on.** The runtime used on the Uno before switched them off. A failed check now stops the program there too. The images grow: Blink from 288 to 628 bytes, Climate Station from 4,480 to 11,504.
- **`Ada.Text_IO` writes into a buffer in memory,** which a debug probe reads (SEGGER RTT). On no board does it reach the serial port. The UART of the crates does, as in Climate Station.
- **`Atomic` objects of 32 bits** work on the Uno.
- **The clock** of the ESP32-C3 is set to 160 MHz.
- **`Long_Float` has 32 bits on the Uno,** like `Float`.

## How a library is made

`setup.sh` fetches ada-machine at a fixed commit. For each library:

1. `prepare.py` lets GPRbuild read the runtime's own project files, with the default settings of its crate. Clang compiles the C and assembler parts. In place of the Ada compiler stands `llvm-gcc`, which only writes down which source is compiled with which switches.
2. `pack.mjs` has the compiler of the IDE compile these sources, adds the crates for the board with [our corrections](../../compiler/README.md#source), and writes one file. It stops if the linker switches in `ada/build/kits.adb` are not those of the runtime.

The runtimes are used unchanged. Alire is not needed for this step.

## What was tested

`check.mjs` builds ada-machine's own tests of the runtimes as the IDE builds a program, and runs them as ada-machine does.

| Library | Passed | Emulator |
|---|---|---|
| `pico`, `pico-tasking`, `pico-embedded` | 13, 22, 32 | rp2040js |
| `uno` | 9 | the one ada-machine has for AVR |
| `esp32c3`, `esp32c3-tasking`, `esp32c3-embedded` | 16, 27, 37 | Espressif's QEMU |

- **Failed: none.** `containers` with `esp32c3-embedded`, too large for the RAM before, now fits.
- **Not run: 18** tests of faults and stack overflow on the Pico, because rp2040js cannot show these.
- **Left out:** tests that need what the IDE cannot say, such as C sources, linker switches or other settings of the runtime. On the Uno also two tests about fault handlers: one is for another chip, the other needs a timer that this emulator lacks; and four that ada-machine leaves out as well, because they are too large for this chip.

The samples and the programs of the other experiments were run too: [Pico and Uno](../browser-compiler/README.md), [ESP32-C3](../esp32c3/README.md).

## Open

- **Real boards.** Blink from the IDE on a Pico and on an Uno would be the first test.
- **Programs that run from the flash of the ESP32-C3.** The runtime can do it (`esp32c3-flash.ld`); the IDE loads everything into the RAM.
- **Alire and CI.** The derived files still name the GCC compilers and their runtimes: no index offers Ada Machine's GNAT-LLVM yet. Its release has a manifest for one.
- **Tasks on the Uno.** ada-machine has a tasking runtime for AVR, but not for a chip with 2 KB of memory.

## Repeat it

```
experiments/native-compiler/setup.sh /path/to/work            # clang, GPRbuild, crates, emulators
WORK=/path/to/work experiments/browser-compiler/setup.sh      # the release of the compiler, and all libraries: dist.sh, two minutes
experiments/esp32c3/setup.sh /path/to/work
WORK=/path/to/work QEMU=/path/to/work/qemu-esp/bin/qemu-system-riscv32 node experiments/runtimes/check.mjs     # four minutes
```
