# Experiment 1: GNAT-LLVM as the native compiler

Question from [PLAN.md](../../PLAN.md): can GNAT-LLVM build Ada Machine programs for RP2040 and ATmega328P, and do they run?

**Result on 2026-12-25: yes in emulators, after repairs. These images have not been run on boards; Blink and Two Tasks from the [browser compiler](../browser-compiler/README.md) have, on a Pico.** Compiler, binder, assembler and linker all came from the GNAT-LLVM release. Two compiler errors had to be repaired for the Uno, none for the Pico.

## What was run

- **Tools:** GNAT-LLVM 16.1.5 (GNAT 16.1.0 front end, LLVM 21.1.8) and its `lld`. For comparison GNAT 16.1.0 for ARM and 15.3.0 for AVR, both GCC.
- **Programs:** ada-machine's BME280 test program, and the IDE's samples `blink` and `climate_station`, all at ada-machine commit `b2f28cf`. The Ada runtimes were compiled from source with the same compiler.
- **Emulators:** simavr 1.7 with ada-machine's own harness, and rp2040js 1.4.4 with the same sensor model.
- **Test:** the BME280 program has to report three measurements of 25.08 °C, and has to reject a sensor with the wrong chip ID. The climate sample has to send the same bytes with both compilers.

| Program | Target | GCC: flash / RAM | LLVM: flash / RAM | Runs |
|---|---|---|---|---|
| BME280 test, I2C | Pico | 9,708 / 2,360 | 14,688 / 2,256 | both |
| BME280 test, SPI | Uno | 11,072 / 560 | 13,794 / 124 | both |
| BME280 test, I2C | Uno | 10,622 / 474 | 13,522 / 60 | both |
| climate_station | Pico | 9,572 / 2,384 | 9,848 / 2,272 | both |
| climate_station | Uno | 10,780 / 310 | 11,908 / 71 | both |
| blink | Pico | 3,940 / 2,240 | 1,488 / 2,064 | both |
| blink | Uno | 410 / 32 | 288 / 2 | both |

Bytes, measured on 2026-12-30. Programs and crates have their run-time checks. Without them, as here until then, the Uno's three larger programs took 7.9 to 10.3 KB, and Climate_Station with LLVM 5.5 KB. RAM is static data; the Pico's includes 2 KB of reserved stack. LLVM uses link-time optimisation here and GCC does not, so this shows that the size is acceptable, not which compiler is better.

## What was wrong

| Finding | Where | Effect | Handled here by |
|---|---|---|---|
| `pragma Machine_Attribute (…, "signal")` is ignored without a message | GNAT-LLVM | Interrupt handlers are compiled as ordinary procedures. The first interrupt corrupts the program | Setting LLVM's `avr_signalcc` in the intermediate code |
| Arrays with a size known only at run time start one byte too low | LLVM, AVR back end | The next call overwrites the first byte, or the array overwrites the return address | Allocating one byte more and starting one byte higher |
| "Optimise for size" is not passed on to LLVM | GNAT-LLVM | Larger code | Marking the functions `minsize optsize` |
| `-ffunction-sections` is ignored without a message | GNAT-LLVM | Unused code stays in the image | Link-time optimisation |
| `System.GCC_Builtins.Sei` does not exist in LLVM | avrada_rts | Does not link | A two-instruction routine |
| `a-tags.adb` does not compile: `SS_Allocate` lacks a parameter that GNAT-LLVM passes. GCC 15.3 and 16.1 compile it | avrada_rts | No tagged types on the Uno | Left out, not needed here |
| GNU linker script syntax, relocations in avr-gcc's debug data | `lld` for AVR | Does not link | Adapted script, debug data removed |

The array error can be reproduced without Ada, from four lines of LLVM IR. LLVM's main branch still has the same setting (`DYNAMIC_STACKALLOC` as `Expand`); it was not tested there. The first two errors belong in bug reports to GNAT-LLVM and LLVM.

Found along the way, independent of the compiler: `Delay_Ms` on the Uno takes about 4.4 times as long as asked. `ATmega328P.Delays` assumes 4 cycles per loop pass.

## What this means for the browser

- **Fewer tools:** compiler, binder and `lld` are enough. With link-time optimisation `lld` generates the machine code, so `clang` was needed only for the repairs and the assembler files. Those can be built in advance, and so can the runtimes.
- **Memory:** compiling the largest units took up to 69 MB.
- **Time:** native, on 4 cores, the BME280 program took 0.4 s to compile and 0.4 s to bind and link. Compiling the Pico runtime took 2.7 s.
- **Download:** the native compiler alone is 106 MB without symbols, 41 MB with gzip and 29 MB with xz, before `lld`. PLAN.md's estimate of 25 to 40 MB for everything is therefore at risk. Leaving out unused LLVM back ends should help.
- **Still from GCC:** libgcc, the C library and the AVR start file. They are linked in as data and need no GCC program at run time.

## Not covered

- **Real boards.** The first try on a Raspberry Pi Pico, with Blink from the browser compiler, failed: the LED stayed dark. `RP2040.GPIO.Configure` did not release the pins from reset, which rp2040js does not notice. [rp2040-gpio-reset.patch](rp2040-gpio-reset.patch) corrects it, and with it Blink runs on that board. `run-pico.mjs` now holds peripherals in reset as the chip does. The emulators still do not check the Pico's boot ROM, clock start-up, flash timing or electrical behaviour. `build.py` verifies the boot2 checksum that the boot ROM tests.
- **Durations on the Uno** were not measured at first: the check only counted LED changes. On a real Uno Blink ran 4.75 times too slowly, with GCC as well: `ATmega328P.Delays` counted 4 cycles for a loop that takes 19, and `Delay_Us` returned at once above 8,191 µs. ada-machine has corrected both since ([501bd48](https://github.com/Ada-Machine-Org/ada-machine/commit/501bd48)); [atmega328p-delays.patch](atmega328p-delays.patch) is that change, for the older version used here. `check.sh` now measures how long the LED is on.
- **Air pressure on the Uno.** An intermediate result in `bme280.adb` did not fit into the 16 bits that `Integer` has there. With checks switched off the pressure was wrong; with checks the program stops. [bme280-pressure.patch](bme280-pressure.patch) corrects it. The figures above include it.
- Tasking runtimes, exceptions that propagate, floating point beyond what these programs use, and the ESP32-C3.
- The repairs work on text and only know the forms that occurred. `build.py` stops when it meets an array of another form. They are a stopgap until the compiler is fixed.

## Repeat it

```
experiments/native-compiler/setup.sh /path/to/work            # about 1.5 GB of downloads, x86-64 Linux
WORK=/path/to/work experiments/native-compiler/check.sh       # builds and runs everything, about a minute
```

To try it on a board, build `blink`, which needs no sensor:

```
WORK=… python3 build.py blink pico llvm      # main.uf2: hold BOOTSEL, plug in, copy it to the drive
WORK=… python3 build.py blink uno llvm       # main.hex: avrdude -c arduino -p m328p -P <port> -U flash:w:main.hex:i
```

The Pico's LED should change every 0.5 s, the Uno's about every 2.2 s because of the delay error above. For the test program, build `spike` and connect a BME280 as described in ada-machine.
