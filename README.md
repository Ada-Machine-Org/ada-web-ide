<a href="https://github.com/Ada-Machine-Org"><img src="assets/logo.png" alt="Ada Machine on GitHub" width="96"></a>

# Ada Machine IDE (click dummy)

A browser-only Ada IDE for [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine), as something to try out. [PLAN.md](PLAN.md) has the reasoning, the feasibility of each part and the order of work.

- **Real:** parsing, layout for the current width, analysis per target, navigation, completion, refactoring. And **the compiler:** GNAT with LLVM runs in the browser, for the Pico and the ESP32-C3 (light, light-tasking and embedded) and the Uno (light), with [Ada Machine's own compiler and runtimes](experiments/runtimes/README.md). Its images can be saved. These runtimes are new and have only been run in emulators so far. With the ones before, Blink and Two Tasks ran on a real Raspberry Pi Pico, and Blink on a real Uno.
- **Runtimes explained:** "Details" in the runtime menu says what works, what does not and what it costs, as the compiler and the runtimes in the page have it.
- **Upload** goes to the Pico over WebUSB and to the Uno and the ESP32-C3 over Web Serial, and the **serial monitor** shows what they report, in Chrome and Edge. The upload to a real Uno works. Otherwise Uno, ESP32-C3 and the monitor have been tested with the real bootloaders in emulators, not with boards.
- **Storage:** folders on this computer (Chrome and Edge) and repositories on github.com and gitlab.com. Committing has only been tried against imitations of these hosts.
- **Alire:** search over the community index, a solver, and crates in pure Ada hosted on GitHub or gitlab.com, compiled with the project.
- **Building elsewhere:** derived files that Alire builds, still with the GCC compilers and their runtimes, and CI templates for GitHub, GitLab, Forgejo and Gitea, which have not run at a hoster yet.
- **Shared sessions:** up to four guests edit the same project, browser to browser, within one network. So far only tried on one computer.
- **Offline:** after the first visit the page opens without a network, and after "Make available offline" or the first build it also compiles. It can be installed as an app. Tried in Chromium only.

**Try it online:** https://ide.ada-machine.org/ (Chrome or Edge recommended; with `https`, or Chrome blocks USB). This is the last release. The state of `main` is published as **beta** at https://ide.ada-machine.org/beta/, with its own drafts and settings. [This workflow](.github/workflows/pages.yml) tests both and proves the Ada units marked `SPARK_Mode` before it publishes them ([how to make a release](#releases)).

## Run

```
npm start                 # http://localhost:8137, no installation needed
npm test                  # offline copy, formatter, analysis, refactorings, compiler messages, facts about the runtimes, upload, storage, crates, shared sessions, Ada modules, the rules for proved units, the language core, project analysis and refactorings against their former JavaScript
npm run test:browser      # clicks through every requirement; needs Playwright and Chromium
node tools/serve.mjs 8137 --offline   # with an offline copy in the browser, as on the published site; changes to files then appear only after "Update"
PART=1/3 npm run test:browser   # a third of it, to run parts in parallel
```

The first Check or Upload loads the compiler, about 16 MB for one board. Drafts are kept in the browser. "Click dummy" at the bottom right resets everything.

## Releases

Versions are named after their day (UTC): `2026.12.27`, and `2026.12.27.2` for a second release on that day. To make one, push a tag with that name on a commit of `main`:

```sh
git tag 2026.12.27 && git push origin 2026.12.27
```

When it is tested and proved, a GitHub release with the files of the site appears, and the site shows it. These files are not built again later. Until there is a first release, the start page shows the beta too. The site is published by a run for `main`, so tests and proofs of its newest commit have to pass too. Do not make releases on GitHub's web page: there they start without the files of the site. To go back, mark an older release as "latest" on GitHub and run the workflow for `main` by hand.

## Try

1. Drag the line between package list and source, and watch the source lay itself out.
2. In `Main`, put the cursor on `Blink` and press F2.
3. Open Targets, add ESP32-C3 and remove Uno. Runtime now offers light-tasking. Choose it, add Uno again, and the runtime drops back to light. Details next to each runtime tells more about it.
4. In `Main`, change `Healthy : Boolean;` to `Healthy : Boolean := 3;` and press Check. The compiler's message appears at its place.
5. Undo it, press Check and save the UF2 file for the Pico.
6. Point at a procedure, or put the cursor on it and press Ctrl+I: stack, instructions and bytes on each target. The command Costs lists them all. For a program with tasks on the Pico it also compares what each task needs with its stack.
   "Show disassembly" there, or Alt+4, or the switch "Disassembly" above the source, shows the machine instructions of the open package or procedure in place of its source, the targets side by side.
7. With an Uno: press Upload, then Connect Uno, and choose its port. Open Monitor and click an event.
8. Press Store and choose an empty folder, or open a public repository with Open from Git.
9. Press + next to Crates, search for `cobs` and add it. Its sources come from GitHub. Write `with COBS;` and press Check.
10. Open the menu, choose Share session and open the link in a second browser window. Paste its reply code into the first one. The others see your IP address, the name you enter, the source and your cursor.
11. With a real Pico: open the project Blink, press Upload, hold BOOTSEL while plugging in the Pico and press Connect Pico. The next time, plugging it in with BOOTSEL held is enough.

12. Open the menu, choose Offline and storage and press "Make available offline". Switch the network off, reload and press Check.

## Offline

The browser keeps a copy of the published site: 8 MB at once, the compiler and the libraries of the boards (1.2 to 14 MB each) when they are used or asked for. A newer version is loaded next to it and taken only after "Update". "Offline and storage" in the menu shows everything the page has stored and deletes it. If the page ever does not open, reload it with Ctrl+Shift+R, or add `?fresh` to its address: once the server answers, that drops the copy but not your draft.

## Upload to the ESP32-C3

Open Blink, choose the target ESP32-C3, press Upload and then Connect ESP32-C3. If the board does not answer, hold BOOT, press and let go of RESET, let go of BOOT, and try again. On Linux your user has to be in the group `dialout` (`uucp` on Arch). Programs are loaded into the RAM: code, constants and variables that have a value together can be up to 299 KB. `Ada.Text_IO` writes into a buffer in memory for a debug probe, not to the serial port.

## Upload to the Pico

- **Linux:** the browser needs permission. Put `SUBSYSTEM=="usb", ATTRS{idVendor}=="2e8a", ATTRS{idProduct}=="0003", MODE="0660", TAG+="uaccess"` into `/etc/udev/rules.d/70-pico.rules` and run `sudo udevadm control --reload`.
- **Windows:** install the WinUSB driver for "RP2 Boot (Interface 1)" once with [Zadig](https://zadig.akeo.ie/).
- **Without either:** save the UF2 file and copy it to the drive RPI-RP2.

## Upload to the Uno, and the monitor

- **Linux:** your account must be allowed to use serial ports. It needs the group `dialout`, or `uucp` on Arch.
- **Pico:** it reports over GP0, not over its USB port. Connect RX of a 3.3 V USB-serial adapter to GP0 and GND to GND.

## Rebuild the data

```
node tools/build-data.mjs <ada-machine checkout>      # package specs and samples
tools/check-samples.sh <ada-machine checkout>         # samples against a native GNAT
tools/vendor-codemirror.sh                            # editor bundle
node tools/build-catalogue.mjs <alire-index checkout> <ada-machine-index checkout>      # what "Add crate" searches in, and the commits it reads manifests at
```

## Change the Ada modules

The logic in `ada/` is compiled to `wasm/`, and both are in the repository. After a change:

```
WORK=<folder of experiments/browser-compiler/setup.sh> tools/build-ada.sh [module]
npm test
tools/prove-ada.sh        # needs GNATprove 16.1.0 in PATH, or GNATPROVE=<its bin/gnatprove>
```

A module that needs units of another one names them in its file `uses`, such as `ada/build/uses`: compile `build` again after a change of the lexer in `ada/language/`.

Each file begins with `pragma Ada_2012` or `pragma Ada_2022`, the lowest version of Ada that it compiles with; `node tools/ada-rules.mjs` refuses a file without.

A comment on its own line stands above what it describes, in specifications as in bodies. Only a short remark on a component, a value, an object or a statement may stand behind it, on the same line. `test/ada-comments.test.mjs` looks for comments that stand below.

GNATprove shows that the lexer (`Tokens`, with `Unicode_Text` and `Unicode_Tables`), the reading of numbers (`Numerals`), the parser (`Syntax`) and their lists (`Growing`) in `ada/language/` have no run-time error, for any text up to 128 MB. The same holds for `CBOR` in `ada/common/`, which reads and writes the values that pass between the page and the modules, and for two parts of the formatter, the words of comments (`Paragraphs`) and the writing of edits (`Text_Edits`). It also holds for the code that decides about what a board sends, whatever that is and in whatever portions: `Esp_Loader`, `Esp_Image` and `Esp_Digests` in `ada/esp/`, `STK500_Uploads`, `Picoboot_Uploads` and `Event_Streams` in `ada/devices/`. Only in the bodies of these units are run-time checks switched off, by a pragma in the file and never by a compiler switch. Preconditions are still checked, because callers may be unproved. The specifications of `Unicode_Tables` and `Esp_Digests`, which proved bodies alone use, have no checks either. The checks of `Growing` are also off for its other element types, which are not proved. Heap and stack running out, correct results and all other units, such as the rest of the formatter, are not covered. `pragma Suppress` anywhere else is refused, see [the plan](PLAN.md#proof-with-gnatprove). GNATprove for Linux is [a download of 473 MB](https://github.com/alire-project/GNAT-FSF-builds/releases/tag/gnatprove-16.1.0-1) that needs no GNAT.

## Experiments

[experiments/native-compiler](experiments/native-compiler/README.md): real Ada Machine programs, built with GNAT-LLVM and run in emulators.
[experiments/browser-compiler](experiments/browser-compiler/README.md): where the compiler in `compiler/` comes from and how it is checked.
[experiments/runtimes](experiments/runtimes/README.md): how the runtimes and crates get into `compiler/`, and their tests.
[experiments/esp32c3](experiments/esp32c3/README.md): programs for the ESP32-C3 and their upload, in Espressif's emulator.
[experiments/serial](experiments/serial/README.md): upload to the Uno with its real bootloaders, and the monitor, in emulators.
[experiments/libadalang](experiments/libadalang/README.md): Libadalang as WebAssembly, measured for name resolution and refactoring; not used by the page.
`node test/random-boards.mjs FOLDER` lets boards answer at random and compares the modules `esp` and `devices` with those of another checkout, call by call. `npm test` does it with recorded results; `node test/random-boards.mjs write` renews them after a change that is meant.
`node test/disasm/check.mjs` compares the disassembly with `llvm-objdump` 18.1, for all codes and for every instruction of the images and libraries. After a change of its lists, `node test/disasm/check.mjs write` renews what the unit test expects.

`WORK=... node test/costs/check.mjs` compares the costs with objdump and with the stack measured in the emulators. It needs the folder made by `experiments/native-compiler/setup.sh`, after `experiments/browser-compiler/check.mjs`. `node test/costs/build.mjs FOLDER` builds more programs for it: for the ESP32-C3, which need Espressif's QEMU, and with tasks.

## Privacy

The page has a [privacy notice](privacy.html). Whoever changes what is stored or sent changes the notice, its date and this section too. Whoever hosts a copy of the IDE needs a notice of their own: that one names this project and GitHub Pages.

Your source is compiled in the browser and stays there until you store the project elsewhere. GitHub or GitLab are contacted only when you open, store or update something there, or load crates. They then see your IP address, and commits show your name and e-mail address. Access tokens are kept in memory until the page is closed. The browser keeps a copy of the IDE itself, without personal data; the page asks its own server for a newer version when it opens, and then at most every 12 hours unless a try failed. Searching for crates asks nobody. When you add a crate from Alire, or load the missing ones of a project, its manifest and sources are loaded from raw.githubusercontent.com and api.github.com, and sources that are on gitlab.com from there: GitHub, and in the second case gitlab.com too, then see your IP address and which crate it is. The dialog says so first. The sources are kept in this browser. In a shared session the source goes to the guests, with the settings and CI files of the project, encrypted and without a server; host and guests see each other's IP address, name and cursor. The site is hosted on GitHub Pages: GitHub [logs the IP addresses of visitors](https://docs.github.com/en/pages/getting-started-with-github-pages/what-is-github-pages#data-collection), under [its privacy statement](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

## Licences

The IDE is under AGPL-3.0-or-later. Ada code that ends up on targets, meaning the samples, the specs in `data/` and everything the IDE generates, is under Apache-2.0 WITH LLVM-exception. The compiler is GNAT, under the GPL, with its [source and notices](compiler/README.md). The name "Ada Machine" and the logo are not under these licences: modified versions need their own name and logo. [LICENSING.md](LICENSING.md) has the details and the third-party parts.
