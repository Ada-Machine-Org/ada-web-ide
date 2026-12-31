# The compiler in the browser

These files are the Ada compiler the IDE loads: GNAT with LLVM, a binder, a linker, and one library per board and runtime. They are separate programs with their own licences, not the IDE's AGPL. They come without any warranty.

| File | What is in it | Licence |
|---|---|---|
| `gnat1.wasm.gz` | [Ada Machine's GNAT-LLVM, release 16.1.7+am.1](https://github.com/Ada-Machine-Org/gnat-llvm/releases/tag/v16.1.7%2Bam.1): GNAT 16.1.0 front end, LLVM and `lld` 21.1.8 | GPL-3.0-or-later; LLVM and lld: Apache-2.0 WITH LLVM-exception, with [parts under BSD and similar licences](licenses/LLVM-third-party.txt) |
| `gnatbind.wasm.gz` | GNAT 16.1.0 binder, from the same release | GPL-3.0-or-later |
| both | WASI C library; in the compiler also libc++ | Apache-2.0 WITH LLVM-exception, MIT and BSD |
| `pico.pack.gz`, `pico-tasking.pack.gz`, `pico-embedded.pack.gz` | [Ada Machine's runtimes](https://github.com/Ada-Machine-Org/ada-machine/tree/rts/runtimes) `light_rp2040`, `light_tasking_rp2040` and `embedded_rp2040`, crates of [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine) | see below |
| `uno.pack.gz` | The same with `light_avr` | see below |
| `esp32c3.pack.gz`, `esp32c3-tasking.pack.gz`, `esp32c3-embedded.pack.gz` | The same with `light_esp32c3`, `light_tasking_esp32c3` and `embedded_esp32c3` | see below |

What the packs add to your firmware:

| Part | Licence |
|---|---|
| The runtimes: Ada library, tasking kernel, start-up code, linker scripts | GPL-3.0-or-later WITH GCC-exception-3.1. Specs from the Ada Reference Manual may be copied freely |
| Second stage of the Pico's boot process | [BSD-3-Clause](licenses/RP2040-boot2.txt): keep the notice when you pass on the firmware |
| Routines the compiler calls (LLVM's compiler-rt), and those that find exception handlers in the embedded runtimes (LLVM's libunwind) | [Apache-2.0 WITH LLVM-exception](licenses/LLVM.txt) |
| On the Uno: integer arithmetic of libgcc | GPL-3.0-or-later WITH GCC-exception-3.1 |
| On the Uno: `Float` arithmetic and memory routines of AVR-LibC | [BSD-3-Clause](licenses/avr-libc.txt): keep the notice when you pass on the firmware |
| `Ada.Numerics.Float_Random` and `Discrete_Random` with an embedded runtime | also the notice of the Mersenne Twister in `s-rannum.adb`, BSD-3-Clause |
| Ada Machine crates | Apache-2.0 WITH LLVM-exception |

The GCC exception lets you license your firmware as you like. The texts are in [licenses/](licenses/).

## Source

This is where the source of these files is, as the GPL asks for:

| Part | Source |
|---|---|
| GNAT | [gcc-mirror/gcc](https://github.com/gcc-mirror/gcc/tree/6afcc4f6da931eb93f3ab001a0dd9650ea71d1ea), GCC 16.1.0 |
| GNAT-LLVM, its patches for GCC and LLVM, and the scripts that build the release | [Ada-Machine-Org/gnat-llvm](https://github.com/Ada-Machine-Org/gnat-llvm/tree/f46c86621b9cacf3a94d301e18279a9255b9a098), tag `v16.1.7+am.1` |
| Ada runtime inside the compiler and inside the modules in `wasm/` | the runtime of GCC 16.1.0 as above, with the changes for WebAssembly in GNAT-LLVM and in [ovenpasta/adawebpack](https://github.com/ovenpasta/adawebpack/tree/d33e1241a438bbf749299ec82d80d4db7b57aa27), and files from [ovenpasta/bb-runtimes](https://github.com/ovenpasta/bb-runtimes/tree/1b0f15a9485e1673ef9acc479e27fd89ae5fc3c2) |
| LLVM bindings | [AdaCore/llvm-bindings](https://github.com/AdaCore/llvm-bindings/tree/1d30e6a8575f82bedb114e469b42cab63b69c8f1) |
| LLVM, lld | [llvm/llvm-project](https://github.com/llvm/llvm-project/tree/llvmorg-21.1.8), release 21.1.8, with the patches in `packaging/ci` of GNAT-LLVM; the large one for WASI comes from YoWASP |
| WASI C library | [wasi-sdk 34](https://github.com/WebAssembly/wasi-sdk/tree/wasi-sdk-34) for the compiler, with its libc++ from [LLVM 23.1.0](https://github.com/llvm/llvm-project/tree/895aa2c896ada719451be2e3673c83da8ddf1141); [wasi-sdk 29](https://github.com/WebAssembly/wasi-sdk/tree/wasi-sdk-29) for the modules in `wasm/` |
| All runtimes for the boards, with their C and assembler parts | [ada-machine, branch rts](https://github.com/Ada-Machine-Org/ada-machine/tree/f7644bc16d7c7c4b6431da19d472782d5e3ba95c/runtimes), unchanged. Its `provenance.csv` names the origin of each file. The Ada source is also inside the packs |
| Crates | [ada-machine](https://github.com/Ada-Machine-Org/ada-machine/tree/b2f28cf3b0eee836dd77eeeba57157b175a214ea), with our changes; the Ada source is inside the packs |
| **Our build scripts** | [experiments/runtimes](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/runtimes) for the packs, [experiments/browser-compiler](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/browser-compiler) to fetch the release. The compiler and the binder are the files of the release, unchanged |

The crates have these corrections (December 2026):

- **All:** `bme280.adb` computes the pressure [without an overflow](../experiments/native-compiler/bme280-pressure.patch) where `Integer` has 16 bits.
- **Pico:** `Configure` in `rp2040-gpio.ads` and `.adb` [releases the pins from reset](../experiments/native-compiler/rp2040-gpio-reset.patch).
- **Uno:** delays in `atmega328p-delays.adb` [have the length they are asked for](../experiments/native-compiler/atmega328p-delays.patch), as in Ada Machine's main branch.
- **ESP32-C3:** `esp32c3-uart0.adb` and `esp32c3_pac-uart0.ads` [use the right clock and registers](../experiments/esp32c3/esp32c3-uart.patch), and there is a clock from [data/crates](../data/crates/esp32c3_hal), which the crate lacks.

A `.pack` file, once unpacked with gzip, starts with a list of its files; `unpack` in `src/compiler/tools.js` reads it.

Something missing or a link gone? [Open an issue](https://github.com/Ada-Machine-Org/ada-web-ide/issues).
