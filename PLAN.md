# Ada Machine IDE: plan

An IDE for [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine) that needs nothing but Chrome: open a project, press Upload, and the same program runs on every board you selected.

This document covers what the click dummy shows, how the product would be built, and what is still unproven. Findings are as of 2026-12-25, against ada-machine commit `b2f28cf`.

## Recommendation

Build it in the order below. The largest risk is settled: **GNAT compiles, binds and links Ada Machine programs in Chrome** ([experiment 2](experiments/browser-compiler/README.md)). Blink and Two Tasks from the browser ran on a real Raspberry Pi Pico, with the compiler and the runtimes used until 2026-12-30. The new ones, both from Ada Machine, have only been tried in emulators. Editing, refactoring, storage and flashing have known solutions, and the click dummy already contains working code for the first two.

## Requirements and decisions

| Requirement | Decision | In the click dummy |
|---|---|---|
| Simple like Arduino IDE | One window, one source view, no tabs. Check, Upload, Targets, Runtime. Results open below only when needed | Works |
| Opinionated presets | A template sets targets, runtime and crates. Adapters and HALs follow from targets and runtime. `alire.toml`, project files and file names are derived and need no editing | Works |
| Alire | Search the index, add a crate, reject crates that do not fit a selected target. `alire.toml` is derived: one shared crate and one per target | **Mostly.** Search over the whole community index, a solver, and the sources of crates written in Ada alone and hosted on GitHub or gitlab.com, compiled with the project. The solver agrees with alr 2.1.0 on 772 of 799 crates. The derived crates build every sample with alr 2.1.0 for the Pico and the Uno; for the ESP32-C3 they only check the sources. To be tried: file lists from the live GitHub API |
| Compiler in the browser | GNAT-LLVM in WebAssembly behind a `CompilerBackend` interface | **Works** for the Pico and the ESP32-C3 (light, light-tasking, embedded) and the Uno (light); its messages appear among the problems. The ESP32-C3 has only been tried in an emulator |
| Git or disk | Git over the REST APIs of github.com and gitlab.com, without a proxy; folders over the File System Access API | **Works.** Committing has only been tried against imitations of both hosts |
| WebUSB, Web Serial | One flasher per target, one device dialog per device | **Works for the Pico** (WebUSB). **Uno** (Web Serial): upload works on a real board. ESP32-C3 and the monitor work in emulators, not yet tried on boards |
| Packages instead of files | The tree shows packages, child packages and symbols. Spec and body are two sides of one package | Works |
| One procedure outside packages | Exactly one library-level procedure, called `Main` or like the project. A second one is refused in the package dialog and reported if typed or pasted | Works |
| Layout follows the width of the view | The source is laid out again whenever the width changes. Stored text is always laid out for 79 columns | Works |
| Several targets at once | Each selected target is analysed, built and flashed separately. Problems say where they occur | Works |
| Runtime limited by the targets | The highest profile that all selected targets support. Higher ones are disabled and name the target that rules them out | Works |
| Runtimes explained on request | Each runtime in the menu keeps its one line; "Details" opens a description of what works, what does not and what it costs ([more](#descriptions-of-the-runtimes)) | Works |
| Refactoring | Rename, move, extract procedure, extract constant, named arguments, organize with clauses, create bodies, quick fixes | Works |
| Keyboard and symbol navigation | Every command has a name in the palette, the frequent ones a key | Works |
| Costs of each subprogram on hover | Own stack, deepest stack with calls, instructions and bytes for each target, from the last build ([details](#costs-of-each-subprogram)) | Works for the Pico, the Uno and the ESP32-C3, and compares tasks on the Pico with their stacks; compared with emulators, not with a board |
| Code in the mouse-over looks as in the editor | Same colours, ligatures and layout as the source view, laid out for the width of the pop-up ([details](#code-in-the-mouse-over)) | Works, also in suggestions, previews of refactorings, references, symbol search and merge conflicts |
| Disassembly view | A switch in the editor shows the machine instructions of the open package under its source lines, the targets side by side ([details](#disassembly-view)) | Works for the Pico, the Uno and the ESP32-C3; the same text as `llvm-objdump` |
| Works without a network | An installable web app that keeps itself and the compiler in the browser; updates only when the person agrees ([details](#offline-web-app)) | Works in Chromium |
| Shared sessions (stretch goal) | A link opens the host's project in another browser, over WebRTC ([details](#shared-sessions-stretch-goal)) | **Works within one network**, with a link and a reply code; tried only with several browser windows on one computer. Different networks need a relay |

Decided on 2026-12-25: a project has exactly one start procedure, package `Board` is the fixed name for target-specific code, and the Nucleo-G474RE is not supported.

## How it behaves

**Fonts and ligatures.** Code is shown in Fira Code, with Ada's compound symbols (`:=`, `=>`, `<=`, `>=`, `/=`, `..`, `**`, `<>`, `<<`, `>>`) drawn joined. The text itself does not change, nor does its width. Exponents are raised a little (`2**8`). Strings keep plain characters. The menu switches ligatures off for this browser. Comments are shown in JetBrains Mono Italic without ligatures: whoever wants an arrow or `≤` there types the Unicode character. Sources are UTF-8.

**Layout.** The formatter changes white space and the case of keywords only. If a layout would lose or double a token, which some broken texts lead to, the text stays as it is. The view is a rendering of the program, so there are no line numbers: places are named by symbol (`Climate.Measure`). Widening the window never shows up in a diff, because what is stored does not depend on it. While the text has a syntax error, layout pauses. The gap at the cursor is left alone while you type.

**Targets.** Only package `Board` differs between targets; it has one variant for each. Everything else is portable and is checked against the profile that all targets share. `Board` is checked against what its own target runs.

| Target | light | light-tasking | embedded | Why it stops |
|---|---|---|---|---|
| Raspberry Pi Pico (RP2040) | yes | yes | yes | |
| ESP32-C3 | experimental | experimental | experimental | |
| Arduino Uno R3 | yes | no | no | It has 2 KB of memory, and tasks need 4 KB |

All runtimes come from [ada-machine's branch `rts`](https://github.com/Ada-Machine-Org/ada-machine/tree/rts/runtimes) ([how](experiments/runtimes/README.md)). None of them has run on a real board yet. For the ESP32-C3 programs run without ESP-IDF, so far in Espressif's QEMU ([experiment 4](experiments/esp32c3/README.md)).

A runtime that was lowered because of a target returns when that target is deselected.

**Refactoring.** Every refactoring is computed, applied to a copy and analysed again for all variants of `Board`, including those of targets that are not selected. If that introduces an error or makes a name mean something else, it is refused with the reason. One Undo takes it back in every package.

**Serial monitor.** Ada Machine logs numbers, not text. The monitor translates them into the names declared in the source (`Events.Alarm_Raised`), and a click leads to the declaration. An event is 7 bytes without a mark where it begins: level, number, value. The monitor takes pauses and the numbers declared in the source as boundaries. The rate comes from `Baud_Hz` in package `Board`.

**Keys.** Chrome does not hand over Ctrl+N, Ctrl+T or Ctrl+W, so nothing depends on them. Ctrl+Alt is avoided because it is AltGr on many European keyboards.

## Where target-specific code lives

- **IDE:** the parser, formatter, refactorings and interface contain no code for a particular board. What the IDE knows about a board is one entry in `src/platform/targets.js`: HAL, memory, runtimes, compiler, USB connection. How to compile for it is one entry in `ada/build/kits.adb`. Which targets a template starts with is in `src/ui/app.js`.
- **Projects:** only package `Board`, with one variant per target.
- **Product:** each upload protocol needs its own flasher (PICOBOOT, STK500v1, the ESP32's ROM loader), and each architecture its compiler back end and runtime. These stay behind `Flasher` and `CompilerBackend`.

A further board needs an entry in `targets.js`, an entry in `ada/build/kits.adb` with a library that `experiments/runtimes/pack.mjs` builds from a runtime of ada-machine, its HAL's package specs in `data/`, a `Board` variant for each template and, in the product, a flasher if its protocol is new.

## Architecture

```
ada/           the logic in Ada, one folder per module         real
wasm/          the same, compiled; loaded by src/core/ada.js
src/ada/       wrappers of ada/language/                       real, no dependencies
src/platform/  data about targets, runtimes, derived files     real
src/compiler/  runs GNAT, binder and linker in workers, as    real
               ada/build/ says
compiler/      the compiler and one library per board and runtime
src/device/    WebUSB and Web Serial for the three boards      real
src/storage/   folders, GitHub and GitLab                      real
src/offline/   the copy of the page in the browser            real; with sw.js
src/session/   protocol, WebRTC, text to tokens and back       real
src/ui/        editor (CodeMirror 6), tree, panels, dialogs    real
data/          package specs from ada-machine, sample projects, facts about the runtimes
```

The page is plain ES modules without a build step. Its logic in JavaScript is a prototype, which moves to `ada/` step by step. New logic is written in Ada from the start.

**Ada modules.** `tools/build-ada.sh` compiles each folder of `ada/` with GNAT-LLVM (the [release 16.1.7+am.1](https://github.com/Ada-Machine-Org/gnat-llvm/releases/tag/v16.1.7%2Bam.1) of Ada Machine, the same that compiles the programs; it has a runtime for WebAssembly) to one file in `wasm/`, about 67 KB compressed with the runtime for a small one, 441 KB for `costs` and 352 KB for `language`. The files are in the repository, so that the page and its tests need no Ada compiler. A call passes a name, a value as [CBOR](#proof-with-gnatprove) and bytes (`ada/common/bridge.ads`, `src/core/ada.js`). Range and overflow checks stay on, except in units that are [proved](#proof-with-gnatprove); an Ada exception becomes a JavaScript error. A module can contain units of another one, which its file `uses` lists: `ada/build/` has the lexer of `ada/language/`.

**Long texts.** A module has a stack of 1 MB. Copies of texts from a project, a compiler's message, a Git host or a crate were taken off it: they are read in place or lie on the heap (`ada/common/long_texts.ads` has the "&" for it). `test/long-texts.test.mjs` passes texts of 1.3 MB to the modules. Values in a manifest may be nested 100 deep, also by dotted names. Open: messages of the parser such as `missing "begin" for` still copy the name in them, so a single name of about 1 MB in broken source stops `language`; the formatter keeps some lists on the stack, 4 bytes for each element of a construct; `devices` and `esp` have copies that were not changed yet.

**If a module breaks down** all the same, for example because its stack is full, its memory cannot be trusted any more. `costs`, `delivery`, `storage` and `selftest` keep nothing between two calls: `src/core/ada.js` starts them anew, and a message says that the last request was not done. `language`, `build`, `alire`, `session`, `devices` and `esp` do keep something, so the page says that it has to be loaded again. The draft is saved first, as it stands in the editor. A draft at which the page breaks down while opening is put aside, so that the next start gets through; it stays in the browser as a copy, which "Offline and storage" lists and deletes but cannot open.

**Costs and instructions in a worker.** The page calls `costs` in a worker of its own (`src/core/aside.js`), because a large program takes it long. An answer that comes after the next build or for another subprogram than the one at the cursor is not shown. If the worker fails, the panel says so, and the next request starts another one.

**Decided on 2026-12-25: in the product, the business logic is written in Ada and compiled to WebAssembly. Only the interface may be TypeScript.**

| Part | Language | Today's prototype |
|---|---|---|
| Parser, formatter, symbol model | Ada, WebAssembly | Done: `ada/language/`, called through `src/ada/` |
| Refactorings | Ada, WebAssembly | Done: `ada/language/` ([more](#projects-and-refactorings-in-ada)), called through `src/ada/refactor.js` |
| Alire: manifests, version sets, solver, project files, checksums | Ada, WebAssembly | Done: `ada/alire/`, called through `src/platform/alire.js` |
| Derived files, CI templates, storage and merging | Ada, WebAssembly | Done: `ada/delivery/`, `ada/storage/` |
| Projects, targets, runtime limits | Ada, WebAssembly | Done: the project analysis in `ada/language/`, called through `src/platform/project.js` and `targets.js`, which also holds the data about targets; what is compiled for a target, places of messages, comparison of runtimes and what does not fit in `ada/build/`; the subprograms with costs in `ada/language/` |
| Upload protocols, the monitor's decoder | Ada, WebAssembly; TypeScript only passes bytes to WebUSB and Web Serial | Done: `ada/devices/` and `ada/esp/`, called from `src/device/` |
| Build plan | Ada, WebAssembly; JavaScript only loads files and runs the tools | Done: `ada/build/`, called from `src/compiler/` ([more](#the-build-plan)) |
| Editor, tree, panels, dialogs, browser interfaces | TypeScript | `src/ui/` |

The JavaScript tests describe the expected behaviour and serve as acceptance tests for the Ada version. The product has three interfaces:

- `CompilerBackend.build(project, target)` reports progress, problems, sizes and an image
- `Flasher.connect()`, `Flasher.write(image)` and `Flasher.monitor()`, one per link type
- `Storage.open()`, `Storage.changes()` and `Storage.commit()`

The compiler and `costs` run in workers. The analysis after a keystroke stays in the page: with a package body of 2,975 lines and three targets, the longest task after each of five keystrokes in Chromium was 69 ms, and three of the five had none over 50 ms. A worker is not needed for texts of that size; much longer ones were not measured.

### Projects and refactorings in Ada

- **Where:** in the module `language`, which holds the syntax trees and worlds that they work on. A module of its own would need every text and tree a second time. `Targets` has the rules about boards and profiles, `Projects` finds what is wrong in a project, `References` finds names, `Plans` applies and checks a change, `Refactorings`, `Moves` and `Quick_Fixes` make them. `Project_Calls` lists the calls.
- **What crosses the border:** a text is sent once, when it has changed, and has a number from then on. A typed letter sends the text it is in and no other; a refactoring gets back only the texts it changed. An analysis stays in the module until the page no longer refers to it.
- **Compared** with the former JavaScript in `test/reference/` by `test/projects.test.mjs`: the analysis of all samples (five choices of boards, each profile) and crate specs, every refactoring at many positions of them, all quick fixes, and damaged and random projects. They are equal except for the corrections below, which `test/reference/projects.mjs` lists.
- **Corrected** on the way, each with a test: names in comments end where a word ends, in any script, and new names may have letters beyond ASCII, except for packages, because files are named after them. Statements can be extracted where `begin` is not alone on its line. Comments between with clauses and arguments stay. Lines that end with CR LF are removed as a whole. "Create body" leaves out imported subprograms. Where the JavaScript stopped with an exception, there is a plan or a reason.
- **Speed**, measured in Node: after a typed letter, analysis of the project, the meaning of the names in the text and the declarations that the package list shows, median of three runs each in turn: 1.3 ms for the largest sample project (JavaScript: 1.7 ms), 15 ms in a text of 3,009 lines (18 ms), 5 ms in a small text next to it (8 ms). Garbage collection comes on top; with it, both versions need about the same processor time in the long text. Finding all places of a name takes about 1 ms there (JavaScript: 0.5 ms).
- **Size of a text:** a change of a text with 1.7 MB works, also if it is a single string or name ([long texts](#architecture)).
- **Cost:** `language.wasm` had 318 KB compressed instead of 173 KB when it moved to Ada, and has 352 KB now. While somebody types, its memory grows until the browser collects what is no longer used: in Node to 54 to 87 MB with a text of 3,000 lines (JavaScript: 39 to 54 MB) and to 22 to 33 MB with the largest sample project (14 to 15 MB); it did not grow further.
- **Not proved:** these packages keep their run-time checks.

### Proof with GNATprove

Range and overflow checks cost size and time in the code that runs on every keystroke. They are switched off only where GNATprove shows that none of them can fail.

- **Proved** in `ada/language/`: `Growing` (lists), `Unicode_Text` with `Unicode_Tables`, `Numerals`, `Tokens` (the lexer) and `Syntax` (the parser). For any text up to 128 MB, including broken Ada and invalid UTF-8, they have no run-time error: no index or value out of range, no overflow, no division by zero, no use of a null pointer or of a variable without a value. The parser also always ends, and no index in its tree, of items, parts or tokens, leads out of a list. Its contracts bound what a token may cost, so that no list outgrows its limit. Of the formatter, two parts are proved, given their preconditions: `Paragraphs` (the words of comments) and `Text_Edits` (writes the edits). 2,656 checks, all proved. `Growing` is generic and is proved in its instances within these units. Its checks are off for the element types of other units too, which are not proved; only its preconditions are checked there.
- **Proved** in `ada/common/`: `CBOR`, which reads and writes the items of what passes between the page and the modules. No data up to 256 MB, however malformed, leads to a run-time error in it. 194 checks, all proved.
- **Proved** in `ada/esp/` and `ada/devices/`: what decides about the bytes of a board, 969 checks, all proved. `Esp_Loader`, `STK500_Uploads` and `Picoboot_Uploads` have no run-time error and come to an end in each call, whatever a board, a cable or the browser answers, in any portions; so does `Event_Streams`, which finds the events for the monitor, and the rows it finds in what has arrived come to an end. `Esp_Image` has none for any ELF file up to 128 MB, `Esp_Digests` (SHA-256, MD5) none for up to 256 MB.
- **Shells:** a step of an upload is a record with a bounded packet and the kind of an error. `Esp` and `Devices.*`, which are not proved, make JSON and texts of it. Lists and sets became arrays of fixed size, and the monitor hands out its rows one by one, so `Growing` was not needed there. `Octets` in `ada/common/` holds the type of the bytes, because `Bridge` is not in SPARK.
- **Same behaviour** towards boards: `test/random-boards.mjs` answers at random, mostly right, else late, damaged, cut or twice. 4.4 million calls to the modules before and after gave the same answers, byte by byte; the tests keep a hash of 660 rounds. The uploads also ran against three real Uno bootloaders in simavr and the real ROM loader of the ESP32-C3 in QEMU. No real board was tried after the change.
- **Found and corrected** on the way, each with a test. The proof did not find them; they showed when the code was split for it. A large ELF file for the ESP32-C3 overflowed the stack and stopped the module: from about 1 MB on, or from about 0.5 MB if most of it is loaded; the image is made on the heap now. An upload to the ESP32-C3 that followed one which had been abandoned began with the progress of the old one.
- **At the border:** callers that are not proved could break a precondition. So preconditions of these units are still checked at run time, with `pragma Assertion_Policy (Pre => Check)`.
- **Not proved:** that heap and stack suffice; that the results are right, for which there are the tests against the former JavaScript; the rest of the formatter, name resolution and all other modules, which keep their run-time checks; that an upload writes the image, which only tests and emulators show; the compiler and GNAT's runtime, whose contracts are trusted.
- **Specifications:** they keep the check of their preconditions as long as anybody calls them who is not proved. `Unicode_Tables` and `Esp_Digests` are used by proved bodies alone and have `pragma Suppress (All_Checks)` too; all other proved units have a caller outside SPARK.
- **Version of Ada:** each file in `ada/`, each sample and each file that the IDE makes begins with `pragma Ada_2012` or `pragma Ada_2022`: the lowest version that it compiles with. The build passes no switch for it, so a construct that is too new is an error. A body or package that a refactoring makes takes the version of the text it comes from; a subprogram that moves into an existing package raises the version there if its own is later. A crate's own switch for the version is passed on as before.
- **Projects:** the compiler in the browser and the project files for GCC leave all run-time checks on, for the Uno too, whose project file switched them off until 2026-12-30. With GCC, Climate_Station takes 10,780 bytes of flash there instead of 8,196, and Blink 410 instead of 412. ada-machine's own runtime projects still switch the checks of the runtime off. Samples have no `pragma Suppress`, because people change them and nobody proves the result.
- **Open, Uno with GCC:** `bme280.adb` of ada-machine overflows on 16-bit integers ([issue 24](https://github.com/Ada-Machine-Org/ada-machine/issues/24)). Without checks the pressure was wrong; with them, Climate_Station built by CI or on a computer stops at the first measurement until the crate is corrected. The library in the browser has the correction.
- **Open, a missing version:** the compiler in the browser accepts Ada 2022 in a file of a project that names no version, GCC in CI only Ada 2012.
- **Rule:** run-time checks are never switched off for a whole build, only by `pragma Suppress` in the file itself. It stands, as `pragma Suppress (All_Checks)`, in the body of every unit that is SPARK as a whole and proved, and nowhere else; such a body has no separate subunits, which the rules would not see; in a specification only if proved bodies alone use it. No `pragma Assume`, no `pragma Annotate (GNATprove, ...)`, no part of such a unit outside SPARK, and no use of a unit of ours that is not marked, because GNATprove would believe its contracts. `tools/prove-ada.sh` refuses anything else, and also checks that GNATprove really analysed each unit and assumed nothing about missing bodies. `npm test` checks the rules for the sources; the workflow runs the whole script, and the site is published only if it succeeds.
- **Not proved in the formatter:** `Layout` and `Documents`. `Layout` builds its document with nested functions that have side effects, which SPARK does not allow, so about 700 lines would have to become procedures. For the printer, the proof would have to show that each token is printed exactly once and in order, else columns and lists are not bounded. No run-time error is known there.
- **Found on the way:** the formatter could lose or double tokens in texts that the parser takes although they are not Ada, as they turn up while somebody types. `(case Y is 1 => 2, when others => 3)` lost `1 => 2,`, and a with clause behind `private` in a package got a second `with`. The JavaScript version did the same. Now `Layout` checks while printing that each token and comment is written once and in order, and gives up all edits if not.
- **Effect of proving the lexer:** `wasm/language.wasm` 469 KB instead of 481 KB (166 instead of 173 KB compressed), the lexer 1.4 ms instead of 1.6 ms for 2,974 lines in Chromium.
- **Effect of proving the parser:** hardly any. `wasm/language.wasm` keeps its size (911 KB, 321 KB compressed). In Node, a text of 2,600 lines takes 1.2 ms in the lexer and 1.4 ms with the parser, as before, and 3.5 ms instead of 3.7 ms to lay out. What is won is that the parser cannot stop with a failed check.
- **Compared:** in 2,084,520 calls (tokens, tree, declarations, layout and hover) with random programs of most constructs, the same with tokens lost, added or swapped, and random keywords, the modules before and after gave the same answers, except where the old one lost or doubled a token. In 103,162 layouts no token was lost. The samples and crate specs are compared with the JavaScript version by `npm test`.
- **Time of the proof:** measured before the units for boards were added, 28 minutes with two jobs from an empty folder, most of them for the parser. GNATprove itself is busy on one core for nearly all of that time, so more cores hardly make it shorter. The workflow therefore proves each folder of `ada/` on a machine of its own and keeps the results, so that only what has changed is proved again. A prover may take 5 seconds for a check, because some need nearly one second, the default, and a slower machine would then fail.
- **Effect of proving the units for boards:** `esp.wasm` has 170 KB instead of 202 KB (60 instead of 68 KB compressed), `devices.wasm` 267 KB instead of 306 KB (85 instead of 94 KB). In Node, best of 90 runs each, the image of an ELF file of 200 KB takes 0.9 ms instead of 1.5 ms; 10,000 events (17 to 18 ms) and uploads without the waiting for the board take about as long as before.

Steps (1), the lexer, and (2), the parser with the two parts of the formatter, are the units above. Open from (2): the rest of the formatter. The next steps, in this order: (3) code that reads untrusted data, which is done: the loader for the ESP32-C3, the board protocols and the reader for what JavaScript passes; (4) name resolution, last or in part.

**CBOR instead of JSON between JavaScript and Ada.** Done. Arguments and answers pass in a binary form of the same values, a part of CBOR ([RFC 8949](https://www.rfc-editor.org/rfc/rfc8949)) in which each value has exactly one form. `ada/common/cbor.ads` describes it, `src/core/cbor.js` is the page's half. The type of the values in Ada (`JSON.Value`) is as before.

- **Accepted:** null, false, true, integers up to 2^53 - 1 in the shortest form, all other finite numbers as 64-bit doubles, UTF-8 texts, arrays and maps with their length before them. The names of a map keep their order, where the RFC's deterministic form would sort them. At most 200 levels and 256 MB.
- **Refused with an error:** everything else, above all lengths left open, tags, byte strings, longer forms than needed, NaN and infinity, invalid UTF-8, a name that comes twice, and data that is cut off or goes on after the value. Finding such a name takes 0.1 s among 40,000 names; with JSON it took 19 s, in which a guest of a shared session could have blocked the host's page. `JSON.Files` finds it in the same way, so a lock with very many names no longer blocks the page.
- **What the page sends:** as with JSON, NaN and infinity become null and half a surrogate pair becomes U+FFFD. A function or BigInt is an error.
- **Not proved:** `JSON.Wire`, which makes values of the items. The values count their references, which SPARK does not allow, so it keeps its run-time checks.
- **JSON text** is read and written by `JSON.Files`, for locks, manifests and settings. `delivery` and `storage` contain all of it; `alire`, `build` and `language` only the writer, for numbers in texts; the other modules nothing.
- **Compared:** in the tests that use the modules, each of 361,537 calls went to the old and the new modules. All answers and errors were the same, except for the line numbers in 11 messages about failed range checks.

| Measured in Node, best of five runs | JSON | CBOR |
|---|---|---|
| Small call (name of a branch) | 3.1 µs | 2.1 µs |
| Shared session: a copy opened and closed | 1.08 ms | 0.70 ms |
| Shared session: state of a copy | 0.80 ms | 0.63 ms |
| Storage: plan of a commit, 49 KB | 0.35 ms | 0.13 ms |
| Storage: reading a project | 0.08 ms | 0.07 ms |
| Analysis after a keystroke, largest sample | 1.7 ms | 1.8 ms |
| `language`, `costs`, `devices`, `esp`, `session`, compressed | 848 KB | 819 KB |
| `alire`, `delivery`, `storage`, compressed | 542 KB | 557 KB |

The analysis after a keystroke is the same within the spread of the measurement: its large answers were bytes before. The page's own half, without Ada, takes up to twice as long as `JSON.parse` and `JSON.stringify` for lists of many small objects (81 instead of 35 µs for the costs of a program); the whole call is still faster. The modules that also need JSON text are 4 to 6 KB larger. The computer was busy with other work during the measurement, so differences of a tenth say nothing.

### Parser

**Decided on 2026-12-25: our own parser is ported to Ada. Libadalang is tried separately for name resolution and refactoring.**

**Decided on 2026-12-29: Libadalang is not used, unless it brings something useful that our own code cannot do.** The compiler in the page does not contain it, so it would be another 2.4 MB. In [experiment 5](experiments/libadalang/README.md) it found the right declaration where two types share a literal and the symbol model did not. The model now looks at the expected type there, as the compiler does ([limits](#known-limits-of-the-analysis)). What Libadalang still knows and the model does not are the declarations of predefined names, SPARK's abstract states and some record components behind an index.

| Option | For | Against |
|---|---|---|
| **Own parser** (`ada/language/`) | Made for source that is being typed and for layout at any width; about 10,000 lines of Ada with formatter and symbol model | Covers what the IDE needs, not all of Ada |
| [Libadalang](https://github.com/AdaCore/libadalang) (Apache-2.0 WITH LLVM-exception) | All of Ada with name resolution, recovers from errors, keeps comments and positions | About 756,000 lines, mostly generated. As WebAssembly a 2.4 MB download, 12 to 31 MB of memory, which grows with every edit, so it has to be started anew now and then |
| [AdaDesigner](https://gitlab.com/adalabs/adadesigner) (GPL-3.0-or-later) | A model for a diagram of package dependencies | Has no parser: it calls Libadalang. Refactoring is a goal, not built yet |

- **Editing and layout** run on every keystroke, so they use the own parser in any case.
- **The experiment** succeeded: after an edit, all references of a name take at most 22 ms and all names of the edited unit at most 54 ms. In the crates Libadalang and the symbol model of that time differed in 78 names, and Libadalang was right each time.
- **State:** parser, formatter, symbol model, project analysis and refactorings are ported. The JavaScript version is kept in `test/reference/` and compared with the Ada version by `test/language.test.mjs`: when it was ported, there was no difference on 2,853 Ada files and several hundred thousand changed or random texts. Since then the Ada version knows more of Ada; `test/reference/differences.mjs` lists what may differ, one error of the JavaScript version is corrected in place, and `test/reference/programs.mjs` holds correct programs in which nothing may be called an error. Text nested deeper than 200 levels is an error.
- **Speed**, measured in Node: laying out a file of 3,064 lines takes about 4 ms (JavaScript: 30 ms), analysing the project after a typed letter: see [below](#projects-and-refactorings-in-ada).
- **Errors:** GNAT in the browser has the last word either way.

## Compiler

| Option | For | Against |
|---|---|---|
| **GNAT-LLVM as WebAssembly** (recommended) | One binary covers ARM, RISC-V and AVR and brings the linker. [Ada Machine's own GNAT-LLVM](https://github.com/Ada-Machine-Org/gnat-llvm) generates code for all three | It ships no Ada runtimes for these targets; ada-machine has them on its branch `rts` |
| GCC's `gnat1` as WebAssembly | Same compiler as today's native builds | Three compilers to port and load |
| Build on a server | Works today | Breaks the requirement and sends source code away. Possible only as an explicit fallback |

**State:** it works in Chrome for all three boards ([experiment 2](experiments/browser-compiler/README.md)). Since 2026-12-31 the page has the files of [Ada Machine's first release of GNAT-LLVM](https://github.com/Ada-Machine-Org/gnat-llvm/releases/tag/v16.1.7%2Bam.1), unchanged; its CI builds them for WebAssembly. Before, they were built here. Images saved before the link step got `-enable-tbaa=false` should be built again. Files for Alire and CI still name the GCC compilers and their runtimes, because no index offers Ada Machine's GNAT-LLVM yet; the release has a manifest for one.

Measured download: 14.1 MB compressed for compiler, binder and linker (1.8 MB of it for RISC-V), plus 1.2 to 2.1 MB per board and runtime, or 5.3 to 6.0 MB for embedded, once. A program then takes about a second to build and at most 52 MB of memory per step. WebAssembly cannot start processes, so the IDE has to call compiler, binder and linker itself.

### The build plan

`ada/build/` decides which tool runs when, on which files and with which options, reads what the tools print and makes the image files. `src/compiler/driver.js` only does what it is told:

- **Steps:** `start` gets the project's texts and the names of the library's files, and answers with jobs. JavaScript runs them side by side in its workers and passes each result to `next`, which names further jobs, until the answer is an image, a list of errors or a sentence why the program does not fit. The Ada module never waits and holds no files of the library.
- **Still JavaScript:** workers, the files kept in memory (WASI), loading, the times, and results of library units kept for the next build. The image for the ESP32-C3 comes from `ada/esp/`.
- **Compared** with the former JavaScript, kept in `test/reference/`, by `test/build.test.mjs`: the same calls of the tools with the same files, and byte for byte the same images, for the samples with each of the seven runtimes; the same messages and places for broken programs, for crates with errors and for thousands of changed or random outputs. One difference: if library units are kept from an earlier build, the progress names units in another order.
- **Time:** the plan takes 2 to 13 ms of a build of 0.5 to 1 s, measured in Node; before it was 0.3 to 1.6 ms. Loading the module (253 KB compressed) takes 8 ms there.

## Alire and several targets

Alire cannot make a dependency depend on the board, so a project with several targets becomes several crates. All of them are derived from what is selected in the top bar:

- **One shared crate** at the root: the packages, `machine` and the adapters, drivers and pure Ada crates. No HAL.
- **One crate per target** in `boards/<target>/`: the shared crate as a pin, the HAL, compiler and runtime in fixed versions, its variant of `Board`, a project file with switches and linker script.

ada-machine's spikes already split `spike1_pico` and `spike1_pico_board` in a similar way. A crate that supports only some targets is refused when it is added, and reported if a target is added later. The Ada module `delivery` writes them, together with `ada-machine.sh`, which builds everything and runs GNATprove. "Derived files" in the project menu shows them, with copy, download and the whole project as .zip; they are stored with the project. The Ada Machine crates are fetched at a fixed commit and pinned by path, because no index offers them in a form that can be built.

Crates from the index are planned once for the project: `ada-machine.lock` holds version, commit and a checksum over the sources of every crate. Versions stay until a crate is added or removed. Undo brings back crates and versions together. A lock counts only for the project it came with: sources in the browser are used if repository, commit, settings and checksum are those of its lock. The manifest names the versions that the plan chose. A crate that a board cannot run is reported by the compiler at its `with` clause.

## Flashing

| Target | Path | State |
|---|---|---|
| Pico | WebUSB, PICOBOOT (`2e8a:0003`). **Implemented** in `ada/devices/` (protocol) and `src/device/pico.js` (transfers), after pico-sdk's `picoboot.h` and the source of the boot ROM | Windows needs a WinUSB driver installed by hand, Linux a udev rule. Fallback: save a UF2 file to the Pico's drive |
| Uno | Web Serial, STK500v1. **Implemented** in `ada/devices/` and `src/device/uno.js`, at 115200 baud and at 57600 for the older bootloader | Tested against optiboot and ATmegaBOOT in simavr ([experiment 3](experiments/serial/README.md)). Blink was uploaded to a real Uno. The dialog shows all ports, because clones use other USB ids |
| ESP32-C3 | Web Serial, our own implementation of the ROM loader's protocol in Ada (`ada/esp/`) | Written from Espressif's documentation, checked against the ROM loader in QEMU, not on a board yet |

- **Permission:** Chrome asks once per device, not once per kind of board. It recognises a device again only if that reports a USB serial number; others have to be picked again after they are plugged in.
- **Uno, broken-off uploads:** the first page holds only a jump to itself until all others are compared, so half a program never runs.
- **One user per port:** an upload takes the port from the monitor and gives it back.
- **Pico, broken-off uploads:** the first sector is erased first and written last. The boot ROM starts nothing without it, so the Pico shows up in bootloader mode again. Everything else is compared with the image before that sector is written.
- **Pico, several boards:** the bootloader's serial number is the same for all Picos of one chip revision, so Chrome's permission covers them all. While an upload waits, the next Pico plugged in with BOOTSEL held is written.
- **Pico:** PICOBOOT exists only in the bootloader, so BOOTSEL has to be held for every upload until Ada Machine programs can restart into it by themselves. Its monitor needs a 3.3 V USB-serial adapter on GP0/GP1, because the programs do not speak USB yet.

## Storage

- **Files:** `alire.toml` at the root, packages in `src/`, one variant of `Board` in `boards/<target>/`. Targets and runtime stand in comments of `alire.toml`, because Alire refuses keys it does not know; crates are its dependencies. In a manifest that somebody edited, only these change. Other derived files are updated unless they were edited by hand. The Ada module `storage` decides what belongs to a project, what has to be written and how versions are merged.
- **Disk:** Chrome's folder access, Chromium only. The IDE keeps the folder handle and offers Reconnect after a reload. It writes only the project's own files, compares them before writing, and never opens `.git`. Changes by other programs are noticed when the page gets the focus.
- **Git:** the REST APIs of github.com and gitlab.com, directly from the page. Public repositories open without a token. Committing needs a personal access token, which is kept in memory only: on GitHub Contents: Read and write for the one repository, on GitLab the scope `api`. Sign-in without a token would need a small service for GitHub.
- **Conflicts:** versions are merged by declaration, statements by lines. Where both sides changed the same place, the person chooses. Nothing is pushed by force.
- **Alire:** the search list comes with the page (`data/crates.json`, rebuilt with `tools/build-catalogue.mjs`). Manifests and single source files are read from `raw.githubusercontent.com`, file lists from `api.github.com` (60 an hour for each IP address without a login). For crates on gitlab.com, also in nested groups, both come from its REST API v4, which answers pages of any origin without a token. GitLab may stop answering an IP address for an hour: that happened after 186 requests in one try and after 12 in another, from an address that others may share, and a crate needs one for each file and for each 100 entries of its list. What was loaded is kept, so a second try goes on from there. Each file is checked against the git checksum in the list. Not checked: the manifests, that the list belongs to the commit, and the archive checksums in the index. Crates with C or assembler, submodules, their own scripts or origins outside GitHub and gitlab.com are refused with the reason; a mirror could widen this. codeberg.org (2 crates) is left out, because it could not be reached to check whether pages may read it. Ada Machine's own index has only `machine` so far, with an address that a page cannot reach.

## Costs of each subprogram

Pointing at a procedure or function also shows what it costs on each selected target, as of the last build. Ctrl+I shows the same at the cursor, and the command Costs lists all subprograms of the project by deepest stack.

- **Source of the figures:** the Ada module `costs` reads the linked ELF file. It decodes the instructions of each subprogram and follows the stack pointer along every path. On AVR the return address is included.
- **Boards:** the module reads Cortex-M0+, AVR and RISC-V as the ESP32-C3 has it (RV32IMC). An instruction it does not know, or a jump it cannot follow, gives "at least" with the reason.
- **Tasks:** on the Pico and the ESP32-C3 the hover and the list show what each task needs of its Storage_Size, and warn when it is too small; Check warns too. The size is read from the debug information of the program: 4,096 bytes if nothing is given, 512 at least. The needs include the runtime's part around the task body and, on the Pico, 36 bytes that an interrupt or a change of tasks saves on the task's stack; the ESP32-C3 saves them elsewhere. With the embedded runtime there is no upper limit once a check fails, because its exception handling is recursive; the figure without that is given separately. Interrupt handlers have a stack of their own, 2,048 bytes and with the embedded runtime 4,096 or 8,192, which is not compared. The runtime does not notice when the stack of a task overflows; the task overwrites other variables.
- **Limits:** recursion has no upper limit. Calls through access values, dispatching and frames whose size depends on data give a lower bound, shown as "at least". Interrupts come on top. A failing check is shown separately. The number of instructions says nothing about loops, so it is not a running time.
- **Names:** the project's units are compiled with `-g`, so that the ELF file says which subprogram comes from which line. The image stays the same.
- **Inlining:** link-time optimisation merges many small subprograms into their callers. The hover then says "inlined into" and the caller; unused ones are "not in the program".
- **Check:** `test/costs/check.mjs` compares the figures with objdump, LLVM's notes and the stack measured in rp2040js, simavr and Espressif's QEMU. In no program was the measured stack deeper than a figure without "at least". `test/costs/build.mjs` builds the programs for the ESP32-C3 and with tasks; there the stack of each task is measured in rp2040js. On the ESP32-C3 the figures of programs with tasks were compared with objdump only; no stack of a task was measured there.
- **Open:** measurements on real boards. The size of a stack that is only known at run time, such as one that depends on a discriminant, is "not known". Tasks in crates are not listed, because crates are compiled without `-g`. The stack for interrupts is not checked.

## Shared sessions (stretch goal)

Several people work on one project at the same time. The host presses Share session and sends a link; whoever opens it is in. Source goes from browser to browser over an encrypted WebRTC data channel, and no server stores it.

**Rules**

- The host's browser holds the project. If the host leaves, the session ends, and guests may keep a copy.
- Each link is for one guest. The host chooses reading or editing when connecting, and can change it later. The host sees who is there, can remove people and can make the link invalid.
- Everybody compiles in their own browser. Only the host commits, saves to the host's folder and uploads to the host's boards. Problems and builds are not shared.
- Others' cursors are shown by symbol (`Climate.Measure`) as well as in the source.
- Undo takes back only one's own changes. After the session, one step of Undo takes the host back to the packages and crates from before it. That version is also kept in the host's browser, and offered when the page is opened again.
- A text that cannot be exchanged, such as a line of more than 8000 bytes, stays with whoever wrote it, and the page says so. What others change in that package waits until the text is corrected; then both are merged.
- A guest's change that would take the host's page long to apply is refused, and a guest who sends too many is removed.

**Exchange of changes.** Everybody's source is laid out for their own window, so text positions mean nothing to the others. What is exchanged is the sequence of tokens and comments. Two people may type at the same time, which calls for a data structure that merges edits (CRDT). It is our own, in Ada (`ada/session/`), after the replicated growable array (RGA): the logic belongs in Ada, its atoms are tokens rather than characters, and undo has to take back only one's own changes. A refactoring travels as one change across all packages. Two refactorings at once can still contradict each other, for example a rename and a new use of the old name; the analysis then shows it as a problem.

**Connecting.** WebRTC cannot connect two browsers from a link alone. They first have to exchange connection data, and GitHub Pages cannot pass it on.

| | For the user | Needs |
|---|---|---|
| A. Own relay (recommended for the product) | Opening the link is enough | A small server for the connection data, and STUN so that browsers find each other across the internet |
| B. No server | The guest sends a reply code back, the host pastes it | Nothing. Reliable only within one network |
| C. Free public relays and STUN servers | Opening the link is enough | Nothing to run, but strangers see the connection data of our users. Not recommended |

B is implemented. No STUN server is asked. Browsers hide local addresses behind `.local` names, so the network has to allow multicast DNS and connections between its devices.

Both sides use the same interface, so A can replace B without touching the rest. Some company networks block direct connections; those need a TURN server, which forwards all traffic, still encrypted. Leave that out until it is missed.

**Security.** The secret in the link stands after the `#`, so it reaches no web server. The relay gets the connection data only encrypted with that secret; otherwise it could put itself between the two browsers. Links expire with the session, and the host confirms each guest. Guests' source is untrusted input: it is only parsed and compiled, never run in the page.

**Order:** (1) token exchange, (2) B, read only, and (3) editing, cursors, undo are done, except for a test between two computers; (4) A is open.

## Continuous integration

Decided on 2026-12-25: the IDE offers CI templates for common Git hosters. The CI builds the project for every selected target and runs GNATprove.

**State:** "Add CI template" in the project menu works, for GitHub Actions, GitLab CI, Forgejo and Gitea. The files were checked with actionlint and GitLab's schema, and some of their build steps were run locally. **None has run at a hoster yet.**

- **Content:** derived from the project, like the manifests: one build job per target with the fixed compiler and runtime versions, one GNATprove job, and the images as artifacts. The IDE updates the file when targets or runtime change, unless it was edited by hand; a checksum in its second line tells. For the ESP32-C3 the job checks the sources and makes no image.
- **Starting point:** ada-machine's own workflow, which builds with Alire and fails on GNATprove errors, not on unproved checks. Whether projects should be stricter is open.
- **Data protection:** CI logs show commit authors to everyone who can read the repository. Templates need no access tokens beyond what the hoster provides to the job.

## Code in the mouse-over

Code that appears when the mouse rests on a name, or with Ctrl+I, is formatted like in the editor.

- **Same rules, not a copy of them:** `src/ui/code.js` decides which part of a text gets which colour, ligature or raised exponent, for the editor and for all other places. Fonts, theme and the ligature switch are the same rules of the style sheet.
- **The declaration:** the call `declaration` of the Ada module "language" (`ada/language/excerpts.ads`) cuts it out of its text and gives it to the formatter, for the columns that fit into the pop-up. It works for every kind of symbol. Parameters, components, literals and heads of bodies are no text that parses on its own, so they are laid out as one line that may break. Comments between the tokens stay.
- **How much is shown:** subprograms, types and records whole, with aspects; generics with their formal part; packages without their contents; tasks and protected units without their private part; bodies up to `is`. What does not fit into the window scrolls, also with the keyboard.
- **The comment below it** stays ordinary text. Names in it that the same package declares are shown as code, unless it is a plain word that starts a sentence.
- **Also elsewhere:** details of suggestions, previews of refactorings, references, symbol search, and the two versions in a merge conflict. Previews keep their lines and their red and green.
- **When the window changes its size,** an open pop-up, the details of a suggestion and the rename box are laid out and placed again.
- **Tests:** declarations of all samples and crates keep their tokens at two widths; every kind of symbol has an expected text; broken text does no harm. A browser test compares colours, fonts, ligatures and exponents of a declaration in the pop-up with the same one in the editor, in light, dark, without ligatures and in a narrow window.
- **Open:** symbol search and merge conflicts colour keywords, literals and comments, but not names of types and packages, because these texts are not analysed there. The descriptions of the runtimes can use `inline` and `block` of `src/ui/code.js`.

## Descriptions of the runtimes

The runtime menu shows one line per runtime. That is enough to choose if you know them, not if you don't. **Works.**

- **On request:** each entry gets a "Details" button that opens the description in the menu, for mouse and keyboard. The short list stays as it is. The command palette has "Describe the runtime" for the selected one. Runtimes that a selected target rules out can be read about too.
- **What it says:** what the runtime is for; for 21 parts of Ada whether they work (tasks, protected objects, delays, exceptions, checks, finalization, heap, secondary stack and others), with the restriction or the missing package behind a no; all restrictions in force; what happens when a check fails or an exception is not handled; which standard packages exist; the size of an empty program and of one with a task.
- **For each selected target:** crate, version and licence of the runtime, clock and interrupts it takes for itself and number of cores used.
- **Compared with the current choice:** what the program gains or loses by switching, and which of its packages need the higher runtime, for each construct. If a lower one is enough, it says so. Packages with syntax errors are named, because nothing is known about them.
- **Where it comes from:** `tools/build-runtimes.mjs` reads restrictions, packages, versions, licence notices, clock, timer and stack sizes from the packs in `compiler/`, compiles the programs of `tools/runtime-programs.mjs` with the compiler of the IDE and writes `data/runtimes.json`. Run it after a pack or the compiler has changed. Only the explanations are written by hand, in `src/platform/runtimes.js`. The text is part of the page.
- **Links from problems:** a message such as "needs light-tasking" has a button "Why", which opens the description at the restriction that caused it; so does the Refactor menu at that place. Messages of the compiler lead there by the restriction, package or runtime file they name.
- **Tests:** `test/runtimes.test.mjs` compiles at least one small program for each statement with each of the seven runtimes, which has to be accepted or refused as `data/runtimes.json` says, and compares all other facts with the packs. That shows what compiles and links. What happens on the board after a failed check is read from the runtime's source and start code and was not tried on boards.
- **Found on the way:** under light-tasking, a program without tasks, protected objects or `Ada.Real_Time` crashed as soon as a function returned a `String`, because the kernel's library replaced the secondary stack without being started. The runtimes of ada-machine do not have this error.
- **In Ada** (`ada/build/runtimes.ads`): the comparison, what a switch means for the packages, and which statement explains an error. The words are in `src/platform/runtimes.js`.
- **Open:** names in the text do not have the editor's colours yet ([code in the mouse-over](#code-in-the-mouse-over)). The mouse-over of a problem has no link; the list of problems has.

## Disassembly view

Shows what the compiler made of the open package or procedure. **Works for the Pico, the Uno and the ESP32-C3**, tested in Chromium.

- **Where:** in the editor, in place of the source. The switch "Disassembly" above it, Alt+4 and the costs in the mouse-over turn it on, at the line of the cursor. There is nothing to choose: the open package decides. Its subprograms follow each other in the order of the source, each under its name, then those of generic instances declared in it. A generic lists the code of all its instances, each with its own name. After them comes what was inlined from the package into other subprograms, only those lines, with a link to the whole; so do the elaboration of the package and default values of its types. Each target has a column of its own, side by side, and buttons hide or show them. A click on a line marks what comes from the same source line on every target; Enter or a double click leads to that line in the source. Following a call takes all columns along. Whatever changes the source, or needs to see it, switches back. If nothing of a package is in the program, the view says so.
- **What it shows:** address, bytes and instruction, grouped under the source line they come from. Calls, jumps, constants behind the code and variables of the project carry their names, and a click follows them; Back returns. Registers of the chip carry their names from Ada Machine's register packages in the pack of the board, for example `UART0.UARTCR`, where the address is known: the values of registers are followed from one instruction to the next. In a subprogram with a table of jumps they are not followed, so fewer names of data and registers appear there; calls have theirs.
- **Moves with the source:** the cursor in the source marks its instructions, and a click or Enter on an instruction marks its line. Code of an inlined subprogram names the way it came. If a line has instructions in several places, all are marked, and a button goes from one to the next. This works by words, not by line numbers, because the editor's layout differs from the one that is compiled. When a package has other words than at the build, nothing is marked in it.
- **From the last build:** the view reads the linked ELF file from which the image is made. The line used last, and those Back leads to, are found again by the names of their subprograms after the next build. After an edit it says that it is out of date, as the costs do. Subprograms of the runtime and of crates are shown alone, by following calls to them; Back returns to the package. What was merged into the start code links to that.
- **How:** the Ada module `costs` has a full decoder for Thumb as on the Cortex-M0+, AVR as on the ATmega328P, and RV32IMC (`ada/costs/decoder.ads`), puts the instructions under their lines, finds the way by which inlined code came (`listings.ads`) and writes the text for copying (`printouts.ads`). It also says from which files each subprogram has code; the view finds by this what belongs to a package. It has grown from about 265 to 435 KB compressed. Which words of the editor belong to a line is found in `src/platform/disassembly.js`: that joins tokens the page already has from `language` with lines from `costs`, and in Ada whole texts would have to be passed for it. The compiler needs no larger download, and the view works offline.
- **Clock cycles:** for the Uno, from the AVR Instruction Set Manual (Microchip DS40002198B, tables 5-2 to 5-6, column AVRe). Branches, skips, `spm` and `sleep` have none, because they do not take one fixed number. Loads and stores are for internal memory. The Pico and the ESP32-C3 have none: both read code through a cache, and no table of the ESP32-C3's core was found to cite.
- **Copying** gives the listing as text, with source lines and names.
- **Large subprograms:** lines are put on the page in parts, and a line further down that is asked for gets the focus once it is there. Decoding runs in a worker, so the page goes on meanwhile. Measured in Chromium on a busy computer, with an artificial program for the ESP32-C3 whose main subprogram has 72,758 instructions: the longest task when the view opens takes 0.4 s, before it was 1.5 to 1.8 s; after a build the page stood still for 0.3 s at most, before it was 44 s, because measuring the costs searched the same list for each step. What is left is reading the answer and putting it on the page.
- **Missing source lines:** crates and runtime libraries are compiled without line information, so their own subprograms have none; where they are inlined into the project, the lines are there. Adding them would mean building the packs again with `-g`. The images are the same as before.
- **Not included:** stepping through the program or reading registers on the board. That needs a debugger, which is not planned.
- **Tests:** `test/disasm/check.mjs` compares with `llvm-objdump` 18.1.3 (`-d -z`, for Thumb `--triple=thumbv6m-none-eabi --mcpu=cortex-m0plus`, for AVR `--mcpu=atmega328p`, for RISC-V `--mattr=+m,+c`): every 16-bit code, a systematic and a seeded random choice of 32-bit codes, and every instruction of the sample images, of further test programs and of ELF files with the whole runtime libraries. `test/disasm.test.mjs` needs no `llvm-objdump`: it compares with sums of its output in `test/disasm/expected.json`, and checks listings of real builds.
- **Differences from `llvm-objdump`:** white space; names in `<>` and remarks behind `@`, which the view gives in its own way; data between code, which is shown as `.word` and `.short` in other portions; and on AVR a code that is no instruction takes two bytes here, not four. Code at odd addresses, which cannot run, is not decoded; it occurs only in the test file with the Uno's whole library.
- **Open:** comparing with the build before, to see what a change did.

## Offline web app

The page is a web app that can be installed and works without a network. A service worker answers requests from a copy in the browser. **Works, tested in Chromium only**, under the address of a project site (`/ada-web-ide/`); the service worker's rules also for a site at the root. Not tried: the published site itself, Firefox, Safari, installing by hand, uploading with the network off.

- **Installing:** a manifest with name, icons and colours. Chrome and Edge can then open the IDE in its own window. The icons are scaled up from the logo of 192 pixels, so the large ones are a little soft.
- **Kept after the first visit:** the page, the Ada modules, the fonts and the crate list, 8.2 MB.
- **Kept after first use, or with "Make available offline":** the compiler, 14.1 MB, and the library of each board and runtime, 1.2 to 2.1 MB, or 5.3 to 6.0 MB for embedded. The dialog "Offline and storage" shows the size first. The button also asks the browser for lasting storage; the dialog says whether it agreed.
- **Works offline:** editing, analysis, refactoring, building, folders on disk, and crates that were already fetched. Uploading and the monitor need nothing from the network either.
- **Needs a network, and says so:** Git hosts, new crates, shared sessions, and a compiler that is not kept yet. Changes to a project from a Git host stay in the browser until they can be committed. "Offline" appears at the bottom.
- **List of files:** `tools/site.mjs` writes the site and `files.json`, with a checksum for each file, when it is published. `tools/serve.mjs --offline` makes the list for each request. It is never committed, so it cannot be out of date. Without `--offline` the local server offers no copy, so that development and the other browser scenes always meet the files as they are.
- **Updates:** files lie in the browser under their checksum, so two versions fit next to each other and share what is the same. Which version is in use is one record (`src/offline/keeper.js`), written only when all files of that version are there and the person has agreed. The service worker (`sw.js`) only reads that record and has no version of its own. An update is refused during a build, an upload, a running monitor or a session, while the draft is not saved, and if another tab says no or does not answer. All tabs change together. A kept compiler is loaded with the update.
- **Nobody is locked out:**
  - A download that breaks off, or meets a file with a wrong checksum, changes nothing and goes on later with what is missing.
  - If files are missing from the copy, or three starts in a row do not succeed, the server answers first. The page then replaces the copy with the server's version. This is the only case in which a version changes without a question.
  - An error in the service worker leads to the network. Ctrl+Shift+R passes it by, and `?fresh` in the address drops the copy as soon as the server has answered.
  - A site that goes back to an older version is an update like any other. One without `files.json`, or with `"version": null`, lets the page offer to remove the copy.
- **No third party:** the service worker answers only GET requests for files of the IDE's own folder that are in the list, and passes everything else by, also requests with an `Authorization` header. The IDE asks its server for a newer version when it opens, and then at most every 12 hours unless a try failed.
- **JavaScript, not Ada:** this part has to work when the Ada modules cannot be loaded.
- **Tests:** `test/offline.test.mjs` runs keeper and service worker against a pretended browser. Browser scenes stop the server and switch the network off, then edit, analyse and compile for the Pico and the Uno; one updates between two versions with a changed project in two tabs; one goes through a version that does not start, a damaged copy, a hard reload, a site without copies and a browser that refuses service workers; one checks that files of two versions never mix and that deleted parts stay deleted.
- **Open:** Firefox and Safari, the first update of the published site, uploading to a board with the network off.

## Versions: release and beta

Decided on 2026-12-27: versions are named after their date, and the site publishes a release, made from a tag, and a beta, made from `main`. **Works in Chromium with a local server; the workflow for tags has not run yet.**

- **Names:** `2026.12.27`, and `2026.12.27.2` for a second release that day, always with two digits for month and day, so that sorting by name sorts by time. The beta is called after the day and the commit of the last change to the site itself; a change to a test or a text is no new version. The dialog behind "Click dummy" names the version, links to its source and leads to the other one.
- **Addresses:** the last release at the root, the beta under `beta/`. GitHub Pages replaces the whole site each time, so `tools/pages.mjs` puts both together.
- **A release is built once.** A tag on a commit of `main` is tested and proved, then its files become a GitHub release. Every later publishing takes them from there and checks them against `files.json`. If they cannot be fetched or do not fit, nothing is published. Only runs for `main` publish; the run for the tag starts one, so a release waits while the newest commit of `main` fails. A tag that is older than an existing release does not become the latest one.
- **Files with their checksum in the address:** compiler, board libraries, Ada modules, data, fonts and the editor component lie under `files/<checksum>/<name>`, once for both versions. They are 96 % of the bytes; with the release and the beta being equal, the site has 43 MB instead of 84 MB. Opening the page takes 68 files with 3.0 MB before compression, the first Check for the Pico and the Uno about 18 MB more.
  - `tools/site.mjs` writes them there and puts their addresses into `src/core/version.js`, the style sheet and the imports of the editor. In the repository every file keeps its path.
  - The page fetches them with `force-cache`: GitHub Pages lets browsers use a file for only 10 minutes without asking, but these never change. Fonts and the editor component are requested by the browser itself, so it asks again after that time. An error is never taken from there: the file is asked for once more.
  - A file of the version before is gone once neither release nor beta has it. A page still open then says that it has to be loaded again; one with an offline copy offers the update.
  - The offline copy of one version takes what the other one's copy has already, after checking it.
  - **Not included:** our own JavaScript, 57 files with 0.5 MB. The files import each other by path, so a new address for one would change all that use it, and import maps, which avoid that, do not work in workers.
- **Kept apart in the browser:** both have the same origin, so the beta uses its own names for drafts, settings, folder access, crate sources and the offline copy. A draft is not taken along; a folder or repository does that. The browser gives a permission for a board or folder to the origin, thus to both.
- **Shared sessions:** a link leads to the version of the person who shares.
- **Tests:** `test/release.test.mjs` for names, contents and the workflow; a browser scene opens both at one address, with and without a network, and deletes the beta's data.

## Data protection (GDPR / DSGVO)

- **Privacy notice:** `privacy.html` is part of the page and of its offline copy, and works without scripts. It says who is asked for what, what the browser stores and why, legal bases, periods and rights. The status bar and "What is real here" lead to it. Open: it names the project but no person, by the maintainer's decision; the contact is a mailbox. Art. 13 GDPR asks for the identity and contact details of the controller, without an exception for projects without profit.
- Git commits contain names and e-mail addresses. In a public repository they are visible to everyone and practically permanent. The commit dialog says so.
- Access tokens and USB serial numbers can be personal data. Keep tokens in memory by default, and do not send serial numbers anywhere. Opening or committing shows the host the person's IP address; the dialog says so.
- A Git or crate proxy processes addresses, tokens and source code. Whoever runs it needs a legal basis, a privacy notice and a deletion period, and usually a processing agreement with the hosting company. Prefer the hosts' APIs without a proxy, and do not log request contents.
- **Shared sessions:** the participants, the relay and the STUN server can see IP addresses, and source, names and cursor positions can be personal data. Before a session starts, the IDE says so and asks. Names are free to choose and need not be real. Whoever runs the relay needs a legal basis and a privacy notice, and should log nothing. The sentence that source stays in this browser then holds only outside a session.
- **Crates:** adding one tells GitHub the IP address and which crate it is, and gitlab.com too if its sources or those of a crate it needs are there. The dialog names both hosts before anything is sent, and marks crates on gitlab.com; so does the offer to load missing sources. Manifests contain names and e-mail addresses of maintainers; they are left out of the search list and are not stored.
- **Releases:** the notes that GitHub writes for a release name the contributors by their GitHub accounts, which are public in the pull requests already.
- **Offline copy:** it holds only files of the IDE, no personal data, no answers of Git hosts and no tokens. Looking for a newer version shows the IP address to the IDE's own server, as opening the page does. Drafts, crate sources and the name of an opened folder are kept in the browser too and can contain names and e-mail addresses. "Offline and storage" lists all of it, for the release or the beta, whichever is open, with a button to delete each and one for everything. The copy is made on the first visit without asking. That is decided; the notice says so and why. § 25 TDDDG allows it only for what is strictly necessary for something the person asked for, which can be read more strictly.
- Fonts and editor are part of the page, so opening it contacts no third party. Keep it that way.

## Order of work

| Step | Result that ends it |
|---|---|
| 1. Compiler, native | GNAT-LLVM builds one Ada Machine crate for RP2040 and ATmega328P and it runs on the board. **Works in emulators; these native images were not tried on boards** ([results](experiments/native-compiler/README.md)) |
| 2. Compiler, browser | The same program built in Chrome, with measured download, memory and time. **Works: Blink and Two Tasks ran on a real Pico and Blink on a real Uno, before the compiler and the runtimes were replaced on 2026-12-30; the others in emulators** ([results](experiments/browser-compiler/README.md)). It is part of the IDE and published with its notices and the way to its source. The build logic is [in Ada](#the-build-plan). Open: UART and I2C on real boards |
| 3. Uno and Pico | Upload and monitor from Chrome on Windows, macOS and Linux. **Upload to the Pico and the Uno and the monitor are implemented and tested against the real boot ROM and the real bootloaders in emulators, and the upload also with a real Uno. Open: the older Uno bootloader and the monitor with real boards, and the other operating systems** |
| 4. Storage | Folder and GitLab or GitHub, including reconnecting and conflicts. **Works; reading was checked against the real hosts, committing only against imitations. Next: a commit to a real test repository, and a real folder on Windows, macOS and Linux** |
| 5. Alire | Dependency solver and fixed build plan for pure Ada crates. **Done**, except for a try against the live GitHub API. Crates on gitlab.com work: two were loaded from the real host with Node, and one of them by the page in Chromium. Open: codeberg.org and other origins |
| 6. ESP32-C3 | Upload from Chrome. **Works in an emulator, also with tasks** ([results](experiments/esp32c3/README.md)). Open: a real board, the reset lines, programs that run from the flash |
| 7. Analysis | Compiler messages replace the built-in checks; navigation and refactoring use [our own symbol model](#parser) |
| 8. Costs on hover | Pointing at a subprogram shows its stack use, instruction count and size for each target, from the last build. **Done for all three boards**, with the stack of each task on the Pico and the ESP32-C3 |
| 9. Web app, offline | The IDE can be installed and, after one visit, opens, edits, builds and uploads without a network ([details](#offline-web-app)). **Done in Chromium, except for an upload with the network off and a try on the published site** |
| 10. Runtimes explained | "Details" shows for each runtime what works, what does not and what it costs on the selected targets, and a program tests each statement ([more](#descriptions-of-the-runtimes)). **Done** |
| 11. Code in the mouse-over | A declaration in the pop-up has the same colours, fonts and layout as in an editor of that width ([details](#code-in-the-mouse-over)). **Done** |
| 12. Disassembly view | For each package of the last build, its instructions with addresses, names and source lines, the same as `llvm-objdump` decodes ([details](#disassembly-view)). **Done for all three boards.** Open: comparing with the build before |
| Stretch goal: shared sessions | Two people in different networks edit the same project from one link, each at their own window width, and both compile it. **Editing together works within one network, tested on one computer; different networks need option A** |

## Licences

Decided on 2026-12-25: AGPL for what runs in the browser, Apache-2.0 WITH LLVM-exception for generated Ada code that ends up on targets. [LICENSING.md](LICENSING.md) draws the line. For the product this means:

- **Compiler:** GNAT is under GPL version 3, which the AGPL version 3 allows to be combined with it (section 13 of both). Its source has to be offered along with the IDE.
- **Uploader for ESP32-C3:** our own code, no third-party library.
- **Runtimes:** they are linked into the firmware and keep their own licence. Those of Ada Machine are GPL-3.0-or-later WITH GCC-exception-3.1, with parts under Apache-2.0 WITH LLVM-exception and BSD ([list](compiler/README.md)). The exception leaves the user's own firmware free of the GPL.

## Known limits of the analysis

- It covers names, arguments, literal ranges, missing bodies and runtime limits. It does not check types in full, so the compiler can find problems that the IDE does not.
- What is selected from an object of a tagged type is never reported as undeclared if it could be an operation. The same holds for a type that extends one whose package is not in the project, such as `Ada.Finalization.Controlled`: its components and operations are not known.
- Overloads are chosen among all that are visible, those of outer scopes and used packages included: by number and names of arguments, by whether a procedure or a function can stand there, and by type where that is plain. Where it is not, Rename refuses instead of guessing, also for a parameter that such a call names. The rename box can take all overloads of the name along; then only calls that may mean something else stay unclear.
- The declarations of a package whose source is not here, such as `Ada.Text_IO`, are not known. A call that fits exactly one subprogram of the project is taken for that one even if such a package is used too.
- A literal that several types have, such as `Ok`, is chosen by the type that its place expects: that of a variable, parameter, component, index, result or of the other operand. In the crates of the Pico and the Uno this agrees with GNAT's cross references for all 570 uses of literals for which GNAT has one. Where the expected type is not found, the literal counts as unclear, and Rename refuses for a literal that could be meant there. In random programs made to confuse it, 4 of about 29,000 uses still got the wrong one, mostly next to the next limit.
- A declaration counts in its whole scope, also ahead of its place. So `X : A := Ok; Ok : Integer;` takes the `Ok` of the first declaration for the variable behind it.
- On ada-machine's own 231 Ada files, layout changed no token and gave the same result when repeated. On 1,569 files of the GNAT 13 runtime, 64 did not parse (preprocessor lines and rare syntax), and 12 checks of repeated or back-and-forth layout found a difference in white space. No token changed.

## Open questions for Ada Machine

1. Ada Machine gets [its own Alire index](https://github.com/RREE/ada-machine-index), so crate names may repeat those of the community index. With both indexes active, though, alr 2.1.0 takes the highest version from either: `rp2040_hal` then means the community's 2.7.1. Version ranges keep them apart: `~0.1.0-dev` selected Ada Machine's `rp2040_hal` and `bme280` in a local test index, `^0.1.0-dev` and `*` did not. They do not help for `avrada_rts`, which has the same version in both. Before the index can be used, its origins must point to a public repository (today a folder on one computer), and the crates' project files must not refer to each other by relative paths. Who changes that in ada-machine?
2. The repository has no written formatting rules. Are the ones derived from its sources acceptable as the standard?
3. For shared sessions: who would run the relay and the STUN server, and where?
4. The log has no mark where an event begins. Could `Machine.Blocking.Log_Sink` send one, so that a reader connected in the middle, or after a lost byte, finds the next event without a pause?
