# Experiment 5: Libadalang in the browser

Question from [PLAN.md](../../PLAN.md): can Libadalang run as WebAssembly and take over name resolution and refactoring?

**Result on 2026-12-25: yes, within the budgets.** Libadalang 27.0.0 with a small driver is a 2.4 MB download. It needs 12 to 17 MB of memory for the sample projects and answers a question about one name in a few milliseconds after an edit.

| Budget | Limit | Measured in Chromium |
|---|---|---|
| Extra download, gzip | 8 MB | 2.4 MB (9.3 MB unpacked) |
| Memory | 200 MB | 17 MB for the largest sample, 31 MB for all crates of the Pico; it grows with every edit, see [Limits](#limits) |
| Answer after an edit, in a worker | 150 ms | At most 22 ms for all references of one name, at most 54 ms for every name in the edited unit |

One figure is over the limit: resolving **all** 5,220 names of 77 units again after an edit takes 173 ms, and 230 ms at worst with the crates of the Uno. Nobody waits for that if the unit on screen goes first.

## Recommendation

**Not followed:** it was decided on 2026-12-29 to do without Libadalang, see [the plan](../../PLAN.md#parser). The rest of this section is the recommendation as it was.

**Use it for navigation, rename and the other refactorings, in its own worker.** Keep the own parser for editing and layout, and GNAT for errors.

- Load it after the page is usable, for example with the compiler. Until then, and if it fails, the symbol model answers.
- The file belongs in `compiler/` as `lal.wasm.gz`, next to the other large files that are loaded on demand. It is not in the repository yet, because nothing uses it.
- It needs the specs of the runtime and the crates, register definitions and generated configuration included. They are in the compiler's library, `compiler/*.pack.gz`, but not in `data/library.json`.
- Start a new instance when memory passes a limit, or after an exception. That takes about 0.06 s for climate_station.
- `src/core/ada.js` has to answer `environ_sizes_get` with "none", as [lal.mjs](lal.mjs) does. Without this the module stops when it starts.

For the sample projects alone the gain is small: the symbol model finds the same declarations. The gain is in larger and less simple programs, see below.

## Time and memory

Median, with the longest single run in brackets, in ms. Headless Chromium 159 on a 2.3 GHz Xeon, in a worker; Node 22 gives similar figures.

| | climate_station, Pico with tasking | All crates of the Pico as one project |
|---|---|---|
| Sources that can be seen / own units / own lines / names | 358 / 10 / 279 / 549 | 364 / 77 / 3,383 / 5,220 |
| Compile the module, once | 41 | |
| Start a new instance | 4 (14) | 4 (6) |
| Hand over the sources | 15 (16) | 17 (19) |
| Parse the project | 2 (4) | 14 (21) |
| Resolve all names, with what that needs of the specs | 38 (60) | 218 (228) |
| References of a name, nothing changed | 0.3 (0.5) | 1.3 (1.8) |
| **After an edit:** parse the unit | 0.6 (1.6) | 1.5 (4.7) |
| parse, then the declaration of one name | 0.7 (4.8) | 1.5 (4.5) |
| parse, then all references of one name | 3.6 (10) | 15 (22) |
| parse, then every name of that unit | 3.8 (15) | 14 (51) |
| parse, then every name of the project | 20 (33) | 173 (197) |
| Memory, MB | 16.3 | 26.3 |

After a declaration is renamed in its own unit only, an edited context gives the same answers as a new one, for every name in all eleven programs. For comparison, the symbol model analyses climate_station completely in about 5 ms.

## Correctness

[compare.mjs](compare.mjs) asks Libadalang and the IDE's symbol model for the declaration of every identifier. GNAT's own cross references, from the `.ali` files, decide who is right.

| Identifiers | Sample projects (9 programs) | All crates of Pico and Uno |
|---|---|---|
| Both name the same declaration | 2,512 | 8,205 |
| They differ | 0 | 78: **Libadalang is right every time** |
| Only Libadalang has an answer | 148 | 1,172 |
| Only the model has an answer | 0 | 6: the model is wrong |
| Neither (names of aspects, attributes and pragmas) | 68 | 1,107 |

- **They differ** where two enumeration types of one package share a literal, for example `Machine.I2C.Ok`. The model takes the first one, so renaming `Ok` would change the wrong names. Since 2026-12-29 it chooses by the expected type, see [the plan](../../PLAN.md#known-limits-of-the-analysis); the numbers above are from before that.
- **Only Libadalang** knows predefined names such as `Boolean`, and `Ada.Real_Time`, `Interfaces` and `System`. The model does not contain these. In the crates it also misses SPARK's abstract states and some record components after an index.
- **Only the model:** it takes the word `Input` in `Global => (Input => ...)` for an enumeration literal.
- GNAT's references seem to contradict in 104 places of the crates. 75 are formal parameters of generics, which GNAT lists under their unit; 29 are `System'To_Address`, where GNAT names the type. Libadalang's answer is right in those I looked at.
- **Without register definitions and generated configuration** (`--bare`) Libadalang fails for 14 names in the Uno's `Board`: `Ticks_Per_Second` depends on a missing unit. The model does not look that far.

## Incomplete source

Nine units were cut after every token, and in a second run each token was left out while the rest stayed: 4,656 broken variants each.

| | Cut | One token missing |
|---|---|---|
| Names left that still resolve | 99.4 % | 94.2 % |
| of these, to another declaration than before (often right, since the text changed) | 0.04 % | 0.2 % |
| Exceptions | 0 | 2 |
| Longest answer for the whole unit | 47 ms | 71 ms |

Both exceptions come from `procedure Main with SPARK_Mode is` without `with` or without `is`: "attempt to insert element already in set". The next question worked, and the repaired text gave the same answers as at first. It is not known whether native Libadalang does the same.

## Limits

- **Memory grows** by 9 KB per edit of `climate.adb` and by about 33 KB per edit of `bme280.adb`, a much longer unit: 105 MB after 2,412 variants. The cause was not searched. Only a new instance gives the memory back.
- Rename itself, and Libadalang's own rewriting, were not tried. The driver finds the places; changing the text would stay with the IDE. The rewriting is left out of the build.
- Measured on one computer. The library for the Pico and the Uno was used; the ESP32-C3 has none.
- Nothing is connected to the page. Sources stay in the browser, comments with personal data in them (DSGVO/GDPR) included.

## Build

```sh
WORK=<folder of experiments/native-compiler/setup.sh> LAL=<empty folder> ./setup.sh
node compare.mjs $LAL/lal.wasm                 # --crates, --bare, --all
node measure.mjs $LAL/lal.wasm                 # --browser, --typing, --typing --gap
```

`--browser` needs Playwright: `NODE_PATH=$(npm root -g)`. The build compiles 145 units in 3 minutes with two jobs, at most 1.2 GB of memory each. A second build in another folder behaved the same but was not identical byte for byte.

| File | What it is |
|---|---|
| [setup.sh](setup.sh) | Fetches the sources at fixed commits and builds |
| [prepare.py](prepare.py) | The changes to them, as patched copies |
| [build.py](build.py) | Compiles and links; `NAMES=1` keeps names to look for a fault |
| [driver/](driver/) | The driver in Ada: units from memory, `open`, `set`, `parse`, `resolve`, `declaration`, `references` |
| [stubs/](stubs/) | What a browser lacks or does not need |

### What had to change

- **Overlapping nodes, a fault of GNAT-LLVM.** For a constrained subtype of a variant record it computes a size without the gap before the variant's components. Libadalang allocates its nodes by that size, so 55 of 263 kinds of nodes overwrote their neighbour. One more component closes the gap. A small example did not show the fault, so it is not reported upstream yet.
- **A signature that does not match.** Libadalang calls a procedure with an `in out` access parameter through a pointer to one with an address. WebAssembly checks this and stops. A wrapper has the right signature.
- **One symbol, two types.** `libadalang-generic_api.adb` exports as an address what its spec imports as an access value. LLVM's verifier refuses that.
- **Left out:** project files (GNATCOLL.Projects, GPR2), the unparser (Prettier_Ada, VSS), processes and terminals.
- **Replaced:** GMP by its own small version, mini-gmp; iconv by a converter for UTF-8 and Latin-1.
- `-gnatn2` makes the compiler fail on units with controlled types, so it is not used.

### Licences

Libadalang, Langkit and AdaSAT: Apache-2.0 WITH LLVM-exception. GNATCOLL: GPL-3.0-or-later with the GCC Runtime Library Exception. mini-gmp: LGPL-3.0-or-later or GPL-2.0-or-later. All can be combined with the IDE's AGPL-3.0-or-later. Nothing of them is in this repository; if the file is added, they go into [LICENSING.md](../../LICENSING.md).
