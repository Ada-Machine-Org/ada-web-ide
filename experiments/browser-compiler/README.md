# Experiment 2: the Ada compiler in the browser

Question from [PLAN.md](../../PLAN.md): can a complete GNAT run in Chrome and build Ada Machine programs, with acceptable download, memory and time?

**Result on 2026-12-25: yes.** GNAT-LLVM's front end, the binder and `lld` run as WebAssembly in a web page and build images for the Pico and the Uno. The images run in emulators, and Blink and Two Tasks also run on a real Raspberry Pi Pico. **The IDE now uses this compiler:** the files are in [`compiler/`](../../compiler/README.md), the code that calls them in `src/compiler/`.

## Measurements

| Download, gzip | MB |
|---|---|
| Compiler and linker, ARM, AVR and RISC-V, in one file (44.6 MB unpacked; 35.2 without RISC-V) | 13.9 (12.1) |
| Binder | 0.2 |
| Pico: runtime, HAL, crates, C library | 1.8 |
| Uno: the same | 0.4 |
| Pico with tasking | 2.1 |
| ESP32-C3, see [experiment 4](../esp32c3/README.md) | 1.8 |
| **Everything, once** | **20.2** |

- **Time** in headless Chromium on 4 cores, files from this computer: 2.7 s for the first program including loading, then 0.4 to 1.3 s per program. A first visit also needs the time to download.
- **Memory:** at most 51 MB per step, with up to four steps at once.
- **Network:** the page contacts no other server. Sources are compiled on the user's computer.

| Program | Target | Native LLVM: flash / RAM | WebAssembly: flash / RAM | Runs in the emulator |
|---|---|---|---|---|
| BME280 test, I2C | Pico | 14,688 / 2,256 | 9,356 / 2,280 | yes |
| BME280 test, SPI | Uno | 9,858 / 124 | 5,250 / 398 | yes |
| BME280 test, I2C | Uno | 10,242 / 60 | 5,250 / 334 | yes |
| climate_station | Pico | 9,852 / 2,272 | 8,668 / 2,296 | yes, sends the same bytes as the GCC build |
| climate_station | Uno | 5,556 / 71 | 4,480 / 87 | yes, sends the same bytes as the GCC build |
| blink | Pico | 1,488 / 2,064 | 1,680 / 2,080 | yes |
| blink | Uno | 272 / 2 | 288 / 2 | yes |
| [basics](src/basics/main.adb): Float, heap, Atomic | Pico, both runtimes | not built | 4,640 / 2,224; with tasking 4,656 / 2,232 | yes, results as expected |
| the same | Uno | not built | 2,162 / 40 | yes, results as expected |
| two_tasks | Pico, light-tasking | not built | 9,120 / 10,352 | yes, two tasks, the LED changes exactly once a second |

Bytes. The native column is [experiment 1](../native-compiler/README.md), which passed its intermediate code through `clang` and other options. The difference in size was not investigated. For the two sample programs Chromium and Node produced identical images; the BME280 test was built in Node only.

## How it works

1. `gnat1` compiles each unit to LLVM bitcode, in up to four workers. Each unit's `.ali` file names the units to compile next.
2. `gnatbind` writes the start-up code, and `gnat1` compiles it.
3. `ld.lld` generates the machine code for the whole program and links it. JavaScript turns the ELF file into UF2 or HEX.

WebAssembly cannot start processes, so `src/compiler/driver.js` calls each tool, and `src/compiler/wasi.js` gives it files kept in memory. The runtimes were compiled by the WebAssembly compiler too. Compiler messages arrive with file, line and column.

## What had to be changed

| Patch | Why |
|---|---|
| `llvm-avr-dynamic-alloca` | Arrays with a size known only at run time started one byte too low on AVR |
| `gnat-llvm`, interrupt handlers | `pragma Machine_Attribute (…, "signal")` and `"interrupt"` were ignored. The patch sets the function attributes that Clang sets |
| `gnat-llvm`, size | "Optimise for size" was not passed on to LLVM |
| `gnat-llvm`, `Add_Ret_Non_Null_Attribute` | Declared with one parameter, defined with two. Harmless natively, a trap in WebAssembly |
| `gcc-no-east-asian-encodings` | The WASI runtime has only UTF-8 and bracket encoding, so the older source encodings are left out |

The first three replace the text repairs of experiment 1. All but the last belong upstream.

GNAT-LLVM numbers the alias tags of a type anew in every unit (`Get_TBAA_Name`). When the linker compares the tags of two units, a store in one and a load in the other look unrelated, and the store can be lost: found with the crate xoshiro, whose `Reset` had no effect. The linker therefore ignores the tags (`-enable-tbaa=false` in `driver.js`), which also covers the prebuilt runtime. This belongs upstream too.

The tasking runtime for the Pico needed three changes in its inline assembler, which `pack.mjs` makes: two instructions in a spelling LLVM does not accept, and one access to a register the Pico does not have, in code that is never called there. The Uno's runtime got the third parameter that GNAT-LLVM passes to the secondary stack; without it, functions returning `String` and tagged types stopped the compiler. The heap was changed on the Uno (`free`) and on the Pico with tasking, which has no compare-and-swap.

## Not covered

- **Real boards**, except Blink and Two Tasks on the Pico and Blink on the Uno: other programs on the Uno, and UART and I2C on the Pico. On the Uno Blink ran at first 4.75 times too slowly, see [the correction](../native-compiler/README.md#not-covered); the corrected one was measured in simavr only. Browsers other than Chromium.
- Interface types on the Uno: the compiler stops on them.
- Stack use is checked for each subprogram on its own, not for calls together, nor for variables whose size depends on data. The stack of a task is not compared with what the task needs.
- The embedded runtime, and other crates than the ones used here. The ESP32-C3 has [its own experiment](../esp32c3/README.md).
- `driver.js` is JavaScript. In the product, build logic is to be Ada.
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
