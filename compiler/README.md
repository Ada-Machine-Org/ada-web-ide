# The compiler in the browser

These files are the Ada compiler the IDE loads: GNAT with LLVM, a binder, a linker, and one library per board and runtime. They are separate programs with their own licences, not the IDE's AGPL. They come without any warranty.

| File | What is in it | Licence |
|---|---|---|
| `gnat1.wasm.gz` | GNAT 16.1.0 front end with [GNAT-LLVM](https://github.com/ovenpasta/gnat-llvm) 16.1.5, LLVM and `lld` 21.1.4 | GPL-3.0-or-later; LLVM and lld: Apache-2.0 WITH LLVM-exception, with [parts under BSD and similar licences](licenses/LLVM-third-party.txt) |
| `gnatbind.wasm.gz` | GNAT 16.1.0 binder | GPL-3.0-or-later |
| both | WASI C library | Apache-2.0 WITH LLVM-exception, MIT and BSD |
| `pico.pack.gz` | Runtime `light_rp2040` 16.1.0, crates of [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine), newlib 4.4.0, libgcc 16.1.0 | see below |
| `pico-tasking.pack.gz` | The same with runtime `light_tasking_rp2040` 16.1.0 | see below |
| `esp32c3.pack.gz` | Runtime `light-rv32im` 16.1.0, crates of Ada Machine, start code, libgcc 16.1.0 | see below |
| `uno.pack.gz` | Runtime `avrada_rts` (Ada Machine's fork), crates of Ada Machine, AVR-LibC 2.2.1, libgcc 15.3.0 | see below |

What the packs add to your firmware:

| Part | Licence |
|---|---|
| `light-rv32im` | GPL-3.0-or-later WITH GCC-exception-3.1 |
| `light_rp2040`, `light_tasking_rp2040` with their start and boot code, libgcc | GPL-3.0-or-later WITH GCC-exception-3.1; register specs: [BSD-3-Clause](licenses/RP2040-registers.txt) |
| `avrada_rts` | GPL-3.0-or-later WITH GCC-exception-3.1; a few files GPL-2.0-or-later with the older GNAT exception. Most files say which. Specs from the Ada Reference Manual may be copied freely; files without a notice fall under the crate's manifest, GPL-2.0-or-later WITH GCC-exception-3.1 |
| Ada Machine crates, start code and linker script for the ESP32-C3 | Apache-2.0 WITH LLVM-exception |
| newlib, AVR-LibC | BSD and similar: keep the notice when you pass on the firmware |

The GCC exception lets you license your firmware as you like. The texts are in [licenses/](licenses/).

## Source

This is where the source of these files is, as the GPL asks for:

| Part | Source |
|---|---|
| GNAT, libgcc for the Pico and the ESP32-C3 | [gcc-mirror/gcc](https://github.com/gcc-mirror/gcc/tree/6afcc4f6da931eb93f3ab001a0dd9650ea71d1ea), GCC 16.1.0 |
| GNAT-LLVM and its patches for GCC | [ovenpasta/gnat-llvm](https://github.com/ovenpasta/gnat-llvm/tree/66cf659c235f6425893dad19ab10404c56b7328d) |
| LLVM bindings | [AdaCore/llvm-bindings](https://github.com/AdaCore/llvm-bindings/tree/1d30e6a8575f82bedb114e469b42cab63b69c8f1) |
| LLVM, lld | [YoWASP/llvm-project](https://github.com/YoWASP/llvm-project/tree/c37f6c36d202f1454181a98a68fda9fb44b45671) |
| WASI C library | [wasi-sdk 29](https://github.com/WebAssembly/wasi-sdk/tree/wasi-sdk-29) |
| Pico runtimes | Ada source is inside the packs, with our changes. Assembler source for start and boot code, and everything else: [damaki/community-bb-runtimes v16.1.0](https://github.com/damaki/community-bb-runtimes/tree/v16.1.0) and the crates `light_rp2040` and `light_tasking_rp2040` 16.1.0 in the Alire index |
| ESP32-C3 runtime | Ada source is inside the pack, unchanged, as GNAT-FSF-builds ships it, tag `gnat-16.1.0-1`; its origin is [AdaCore/bb-runtimes](https://github.com/AdaCore/bb-runtimes) |
| ESP32-C3 start code, linker script | [experiments/esp32c3/support](../experiments/esp32c3/support) |
| Uno runtime, crates | Ada source is inside the pack, with our changes. Assembler source and everything else: [ada-machine](https://github.com/Ada-Machine-Org/ada-machine/tree/b2f28cf3b0eee836dd77eeeba57157b175a214ea) |
| libgcc for the Uno | [gcc-mirror/gcc](https://github.com/gcc-mirror/gcc/tree/releases/gcc-15.3.0), GCC 15.3.0 |
| newlib 4.4.0 | [sourceware.org](https://sourceware.org/pub/newlib/) |
| AVR-LibC 2.2.1 | [avrdudes/avr-libc](https://github.com/avrdudes/avr-libc/tree/avr-libc-2_2_1-release) |
| How libgcc and the C libraries were built | [GNAT-FSF-builds](https://github.com/alire-project/GNAT-FSF-builds), tags `gnat-16.1.0-1` and `gnat-15.3.0-1`. We take them as built there |
| **Our changes and build scripts** | [experiments/browser-compiler](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/browser-compiler), with the C parts in [experiments/native-compiler](https://github.com/Ada-Machine-Org/ada-web-ide/tree/main/experiments/native-compiler) |

The Pico packs contain Ada Machine's `rp2040-gpio.ads` and `.adb` with [one correction](../experiments/native-compiler/rp2040-gpio-reset.patch) (December 2026): `Configure` releases the pins from reset.

The Uno pack contains Ada Machine's `atmega328p-delays.adb` with [one correction](../experiments/native-compiler/atmega328p-delays.patch) from its own main branch (December 2026): delays have the length they are asked for.

The ESP32-C3 pack contains Ada Machine's `esp32c3-uart0.adb` and `esp32c3_pac-uart0.ads` with [corrections](../experiments/esp32c3/esp32c3-uart.patch) (December 2026), and a clock from [data/crates](../data/crates/esp32c3_hal) that the crate lacks.

`setup.sh` fetches these versions, applies the patches, builds the compiler and compiles the runtimes. Only libgcc, the C libraries and the start code come ready-made from the toolchains of the native experiment. `pack.mjs` changes `s-bbcppr.adb`, `s-bcpcst.adb`, `s-bbbosu.adb` and `s-memory.adb` of `light_tasking_rp2040` and `s-secsta.ads`, `s-secsta.adb` and `s-memory.adb` of `avrada_rts` (December 2026); each says so at its top.

A `.pack` file, once unpacked with gzip, starts with a list of its files; `unpack` in `src/compiler/tools.js` reads it.

Something missing or a link gone? [Open an issue](https://github.com/Ada-Machine-Org/ada-web-ide/issues).
