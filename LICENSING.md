# Licensing

| What | Licence |
|---|---|
| The IDE: everything in this repository that is not listed below | [AGPL-3.0-or-later](LICENSE.txt) |
| Code for targets: `data/`, `experiments/esp32c3/support/`, and Ada code the IDE generates | [Apache-2.0 WITH LLVM-exception](data/LICENSE.txt) |
| `compiler/`: the Ada compiler, runtimes and libraries, as separate programs | GPL-3.0-or-later and others, see [compiler/README.md](compiler/README.md), which also says where the source is |
| `wasm/`: the Ada modules of the IDE, built from `ada/` | AGPL-3.0-or-later. They contain GNAT's runtime, GPL-3.0-or-later WITH GCC-exception-3.1, and the [WASI C library](compiler/licenses/wasi-libc.txt); source: [compiler/README.md](compiler/README.md#source) |
| `vendor/codemirror.js` | MIT, notices in [vendor/LICENSE-codemirror.txt](vendor/LICENSE-codemirror.txt) |
| `fonts/` | SIL Open Font License 1.1, texts in `fonts/` |
| `assets/logo.png`, `assets/icon-512.png`, `assets/icon-maskable-512.png` | Logo of the [Ada Machine organisation](https://github.com/Ada-Machine-Org), cropped and scaled, also as icons of the web app. All rights reserved, see [Name and logo](#name-and-logo) |

Copyright (C) 2026 the Ada Machine IDE authors, except where a file says otherwise.
`data/library.json` contains package specs and a sample project from [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine), under the same licence as the rest of `data/`.
`data/crates.json` lists the crates of the [Alire community index](https://github.com/alire-project/alire-index), GPL-3.0, and of the [Ada Machine index](https://github.com/RREE/ada-machine-index): names, descriptions, tags, licences and versions, without the authors.
`data/runtimes.json` holds facts read from the runtimes in `compiler/`: names, versions, restrictions, package names and sizes. It contains no source of them.
Crates that you add are loaded from their authors' repositories, are not part of this repository, and keep their own licences.

## Name and logo

"Ada Machine" and the Ada Machine logo are not covered by the licences above. All rights reserved. In line with section 7(e) of the AGPL, no trademark rights are granted.

**Allowed without asking:** naming the project truthfully ("works with Ada Machine", "based on Ada Machine"), using the logo to link to or report on the project, and passing on unmodified copies.

**Needs written permission:** using the name or logo for modified versions, other products or services, merchandise, or domain and organisation names, and anything that suggests endorsement.

Modified versions must remove the logo and use a different name.

## Generated Ada code

Some Ada code is part of the IDE's own source files, for example the skeleton of a new package, a body stub or a completion. As an additional permission under section 7 of the AGPL, version 3:

> Ada source text, project files, Alire manifests, build scripts and CI files that the IDE writes into a user's project, and the parts of the IDE's source files that are copied or adapted into them, may be used under Apache-2.0 WITH LLVM-exception instead of the AGPL.

So neither a project made with the IDE nor the firmware built from it falls under the AGPL for that reason. Code that users write stays theirs, under the licence they choose.

## Running a modified version for others

Section 13 of the AGPL applies: a modified version that people use over a network has to offer them its source code. The dialog behind "Click dummy" links to the source. A modified version has to change that link, `SOURCE` in `src/ui/dialogs.js`, to its own source.

## Not covered here

Runtimes and crates that a build links into the firmware keep their own licences: [what the compiler in the browser adds](compiler/README.md).
