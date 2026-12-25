# Licensing

| What | Licence |
|---|---|
| The IDE: everything in this repository that is not listed below | [AGPL-3.0-or-later](LICENSE.txt) |
| Ada code for targets: `data/`, and Ada code the IDE generates | [Apache-2.0 WITH LLVM-exception](data/LICENSE.txt) |
| `vendor/codemirror.js` | MIT, notices in [vendor/LICENSE-codemirror.txt](vendor/LICENSE-codemirror.txt) |
| `fonts/` | SIL Open Font License 1.1, texts in `fonts/` |
| `assets/logo.png` | Logo of the [Ada Machine organisation](https://github.com/Ada-Machine-Org), cropped and scaled. Not covered by the licences above; its terms are not stated yet |

Copyright (C) 2026 the Ada web IDE authors, except where a file says otherwise.
`data/library.json` contains package specs and a sample project from [Ada Machine](https://github.com/Ada-Machine-Org/ada-machine), under the same licence as the rest of `data/`.

## Generated Ada code

Some Ada code is part of the IDE's own source files, for example the skeleton of a new package, a body stub or a completion. As an additional permission under section 7 of the AGPL, version 3:

> Ada source text, project files and Alire manifests that the IDE writes into a user's project, and the parts of the IDE's source files that are copied or adapted into them, may be used under Apache-2.0 WITH LLVM-exception instead of the AGPL.

So neither a project made with the IDE nor the firmware built from it falls under the AGPL for that reason. Code that users write stays theirs, under the licence they choose.

## Running a modified version for others

Section 13 of the AGPL applies: a modified version that people use over a network has to offer them its source code. The dialog behind "Click dummy" links to the source. A modified version has to change that link, `SOURCE` in `src/ui/dialogs.js`, to its own source.

## Not covered here

Runtimes and crates that a build links into the firmware keep their own licences.
