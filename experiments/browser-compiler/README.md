# Experiment 2: the Ada compiler in the browser

Question from [PLAN.md](../../PLAN.md): can a complete GNAT run in Chrome and build Ada Machine programs, with acceptable download, memory and time?

**Result on 2026-12-25: yes.** GNAT-LLVM's front end, the binder and `lld` run as WebAssembly in a web page and build images for the Pico and the Uno. The images run in emulators, and Blink and Two Tasks also ran on a real Raspberry Pi Pico. **The IDE uses this compiler:** the files are in [`compiler/`](../../compiler/README.md), the code that calls them in `src/compiler/`.

**Since 2026-12-30** the compiler is built from [Ada Machine's GNAT-LLVM](https://github.com/Ada-Machine-Org/gnat-llvm), branch `master`, and the runtimes come from [ada-machine's branch `rts`](../runtimes/README.md). These two have only run in emulators so far.

## Measurements

| Download, gzip | MB |
|---|---|
| Compiler and linker, ARM, AVR and RISC-V, in one file (44.6 MB unpacked; 35.2 without RISC-V) | 13.9 (12.1) |
| Binder | 0.2 |
| Pico: runtime and crates | 1.4 |
| Pico with tasking, with embedded | 1.7, 5.3 |
| Uno | 1.2 |
| ESP32-C3, see [experiment 4](../esp32c3/README.md) | 1.7 |
| ESP32-C3 with tasking, with embedded | 2.1, 5.9 |
| **Everything, once** | **33.4** |

- **Time** in headless Chromium on 4 cores, files from this computer: 2.7 s for the first program including loading, then 0.4 to 1.3 s per program. A first visit also needs the time to download.
- **Memory:** at most 51 MB per step, with up to four steps at once.
- **Network:** the page contacts no other server. Sources are compiled on the user's computer.

| Program | Target | Native LLVM: flash / RAM | WebAssembly: flash / RAM | Runs in the emulator |
|---|---|---|---|---|
| BME280 test, I2C | Pico | 14,688 / 2,256 | 11,944 / 5,292 | yes |
| BME280 test, SPI | Uno | 9,858 / 124 | 12,672 / 685 | yes |
| BME280 test, I2C | Uno | 10,242 / 60 | 12,288 / 581 | yes |
| climate_station | Pico | 9,852 / 2,272 | 11,240 / 5,304 | yes, sends the same bytes as the GCC build |
| climate_station | Uno | 5,556 / 71 | 11,504 / 396 | yes, sends the same bytes as the GCC build |
| blink | Pico | 1,488 / 2,064 | 4,784 / 5,232 | yes |
| blink | Uno | 272 / 2 | 628 / 219 | yes, the LED is on for 500.8 ms |
| [basics](src/basics/main.adb): Float, heap, Atomic | Pico: light, light-tasking, embedded | not built | 7,556 / 5,236; 8,344 / 5,256; 29,856 / 21,720 | yes, results as expected |
| the same | Uno | not built | 2,622 / 291 | yes, results as expected |
| two_tasks | Pico, light-tasking | not built | 12,056 / 14,384 | yes, two tasks, the LED changes exactly once a second |

Bytes. The native column is [experiment 1](../native-compiler/README.md): another compiler, the runtimes used before, which switched checks off on the Uno, and other options. On the Pico the RAM includes the stack of the main program, 4 KB instead of 2 KB, and 1 KB for the console.

## How it works

1. `gnat1` compiles each unit to LLVM bitcode, in up to four workers. Each unit's `.ali` file names the units to compile next.
2. `gnatbind` writes the start-up code, and `gnat1` compiles it.
3. `ld.lld` generates the machine code for the whole program and links it. JavaScript turns the ELF file into UF2 or HEX.

WebAssembly cannot start processes, so `src/compiler/driver.js` calls each tool in the order that the plan in `ada/build/` gives, and `src/compiler/wasi.js` gives it files kept in memory. The runtimes were compiled by the WebAssembly compiler too. Compiler messages arrive with file, line and column.

## What had to be changed

| Change | Why |
|---|---|
| `patches/gcc-no-east-asian-encodings` | The WASI runtime has only UTF-8 and bracket encoding, so the older source encodings are left out |
| `patches/gnat-llvm-discriminant-of-task` | A task type whose discriminant gives the size of its stack stopped the compiler when it wrote debug information. Belongs into GNAT-LLVM |
| `src/main.cc` | One program holds the compiler and the linker, and catches what would end the process |

Everything else comes with Ada Machine's GNAT-LLVM: its patches for GCC and LLVM, and corrections that this experiment first made on its own (interrupt handlers and arrays of dynamic size on AVR, "optimise for size", a wrong number of parameters).

GNAT-LLVM used to number the alias tags of a type anew in every unit. When the linker compared the tags of two units, a store in one and a load in the other looked unrelated, and the store could be lost: found with the crate xoshiro, whose `Reset` had no effect. That is corrected in Ada Machine's version. The linker still ignores the tags (`-enable-tbaa=false` in `ada/build/plans.adb`), because programs have only been tested that way.

## Not covered

- **Real boards:** nothing built with this compiler and these runtimes has run on one. With the ones before, Blink and Two Tasks ran on a Pico and Blink on an Uno. On the Uno Blink ran at first 4.75 times too slowly, see [the correction](../native-compiler/README.md#not-covered); the corrected one was measured in simavr only. Browsers other than Chromium.
- Interface types on the Uno: the compiler stops on them.
- The compiler does not limit the use of the stack. The IDE compares it after a build, see [Costs](../../PLAN.md#costs-of-each-subprogram).
- Other crates than the ones used here. The ESP32-C3 has [its own experiment](../esp32c3/README.md).
- `setup.sh` puts together steps that were run one by one. Generating, building, packing and testing were run as scripts; `setup.sh` itself was not run from start to end.

## Repeat it

```
experiments/native-compiler/setup.sh /path/to/work               # tools and emulators
WORK=/path/to/work experiments/native-compiler/check.sh          # needed: its results are used here
WORK=/path/to/work experiments/browser-compiler/setup.sh         # about an hour on 4 cores, 12 GB
cd experiments/browser-compiler
WORK=/path/to/work node check.mjs ../../compiler                 # build in Node, run in emulators
WORK=/path/to/work node crates.mjs /path/to/images               # seven crates of the Alire index in one program, needs GitHub
```
