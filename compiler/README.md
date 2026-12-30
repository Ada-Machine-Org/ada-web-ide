# The compiler in the browser

These files are the Ada compiler the IDE loads: GNAT with LLVM, a binder, a linker, and one library per board and runtime. They are separate programs with their own licences, not the IDE's AGPL. They come without any warranty.

| File | What is in it | Licence |
|---|---|---|
| `gnat1.wasm.gz` | GNAT 16.1.0 front end with [Ada Machine's GNAT-LLVM](https://github.com/Ada-Machine-Org/gnat-llvm), LLVM and `lld` 21.1.4 | GPL-3.0-or-later; LLVM and lld: Apache-2.0 WITH LLVM-exception, with [parts under BSD and similar licences](licenses/LLVM-third-party.txt) |
| `gnatbind.wasm.gz` | GNAT 16.1.0 binder | GPL-3.0-or-later |
| both | WASI C library | Apache-2.0 WITH LLVM-exception, MIT and BSD |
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
| GNAT-LLVM and its patches for GCC and LLVM | [Ada-Machine-Org/gnat-llvm](https://github.com/Ada-Machine-Org/gnat-llvm/tree/e193ea538a6b69e25e211f8825fc29eaa3f441c4) |
| Ada runtime inside the compiler and inside the modules in `wasm/` | [ovenpasta/gnat-llvm](https://github.com/ovenpasta/gnat-llvm/tree/66cf659c235f6425893dad19ab10404c56b7328d), release 16.1.5: its build for WebAssembly of the runtime of GCC 16.1.0 |
| LLVM bindings | [AdaCore/llvm-bindings](https://github.com/AdaCore/llvm-bindings/tree/1d30e6a8575f82bedb114e469b42cab63b69c8f1) |
| LLVM, lld | [YoWASP/llvm-project](https://github.com/YoWASP/llvm-project/tree/c37f6c36d202f1454181a98a68fda9fb44b45671) |
| WASI C library | [wasi-sdk 29](https://github.com/WebAssembly/wasi-sdk/tree/wasi-sdk-29) |
| All runtimes for the boards, with their C and assembler parts | [ada-machine, branch rts](https://github.com/Ada-Machine-Org/ada-machine/tree/2f81bf7eb37f106f1bdae275a69b2b73611e0676/runtimes), unchanged. Its `provenance.csv` names the origin of each file. The Ada source is also inside the packs |
| Crates | [ada-machine](https://github.com/Ada-Machine-Org/ada-machine/tree/b2f28cf3b0eee836dd77eeeba57157b175a214ea), with our changes; the Ada source is inside the packs |
| **Our changes and build scripts** | [experiments/browser-compiler](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/browser-compiler) for the compiler, [experiments/runtimes](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/runtimes) for the packs |

The crates have these corrections (December 2026):

- **All:** `bme280.adb` computes the pressure [without an overflow](../experiments/native-compiler/bme280-pressure.patch) where `Integer` has 16 bits.
- **Pico:** `Configure` in `rp2040-gpio.ads` and `.adb` [releases the pins from reset](../experiments/native-compiler/rp2040-gpio-reset.patch).
- **Uno:** delays in `atmega328p-delays.adb` [have the length they are asked for](../experiments/native-compiler/atmega328p-delays.patch), as in Ada Machine's main branch.
- **ESP32-C3:** `esp32c3-uart0.adb` and `esp32c3_pac-uart0.ads` [use the right clock and registers](../experiments/esp32c3/esp32c3-uart.patch), and there is a clock from [data/crates](../data/crates/esp32c3_hal), which the crate lacks.

A `.pack` file, once unpacked with gzip, starts with a list of its files; `unpack` in `src/compiler/tools.js` reads it.

Something missing or a link gone? [Open an issue](https://github.com/Ada-Machine-Org/ada-web-ide/issues).
