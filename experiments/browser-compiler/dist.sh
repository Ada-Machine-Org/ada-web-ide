#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Puts what the IDE loads into compiler/: the released compiler and one library per kit. WORK=... dist.sh      after setup.sh, which runs it
set -euo pipefail
cd "$(dirname "$0")"; out=../../compiler WC=$WORK/browser
../runtimes/setup.sh "$WORK"; rm -rf "$WC/packs"; mkdir "$WC/packs"
printf '%s\n' {pico,esp32c3}{-embedded,-tasking,} uno | JOBS=${JOBS:-2} xargs -P2 -I{} node ../runtimes/pack.mjs {} "$WC/dist" "$WC/packs/{}.pack.gz"      # two at a time, four jobs
cp "$WC"/packs/*.pack.gz "$WC"/dist/{gnat1,gnatbind}.wasm.gz $out/     # only if every unit of every runtime compiled
node ../../tools/build-runtimes.mjs     # what the IDE says about the runtimes
