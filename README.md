<a href="https://github.com/Ada-Machine-Org"><img src="assets/logo.png" alt="Ada Machine on GitHub" width="96"></a>

# Ada Machine IDE (click dummy)

A browser-only Ada IDE for [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine), as something to try out. [PLAN.md](PLAN.md) has the reasoning, the feasibility of each part and the order of work.

**Real:** parsing, layout for the current width, analysis per target, navigation, completion, refactoring.
**Simulated:** compiler, sizes, boards, upload, monitor readings, Git, folder access.

**Try it online:** https://ada-machine-org.github.io/ada-web-ide/ (Chrome or Edge recommended). [This workflow](.github/workflows/pages.yml) tests and publishes every push to `main`.

## Run

```
npm start                 # http://localhost:8137, no installation needed
npm test                  # formatter, analysis, refactorings (38 tests)
npm run test:browser      # clicks through every requirement; needs Playwright and Chromium
PART=1/3 npm run test:browser   # a third of it, to run parts in parallel
```

Drafts are kept in the browser. "Click dummy" at the bottom right resets everything.

## Try

1. Drag the line between package list and source, and watch the source lay itself out.
2. In `Main`, put the cursor on `Blink` and press F2.
3. Open Targets, add ESP32-C3 and remove Uno. Runtime now offers light-tasking. Choose it, add Uno again, and the runtime drops back to light.
4. Press Upload, connect both boards and click an event in the monitor.

## Rebuild the data

```
node tools/build-data.mjs <ada-machine checkout>      # package specs and samples
tools/check-samples.sh <ada-machine checkout>         # samples against a native GNAT
tools/vendor-codemirror.sh                            # editor bundle
```

## Experiments

[experiments/native-compiler](experiments/native-compiler/README.md): real Ada Machine programs, built with GNAT-LLVM and run in emulators.

## Licences

The IDE is under AGPL-3.0-or-later. Ada code that ends up on targets, meaning the samples, the specs in `data/` and everything the IDE generates, is under Apache-2.0 WITH LLVM-exception. The name "Ada Machine" and the logo are not under these licences: modified versions need their own name and logo. [LICENSING.md](LICENSING.md) has the details and the third-party parts.
