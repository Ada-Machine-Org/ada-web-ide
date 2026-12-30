#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Puts what the IDE loads into compiler/: the compiler from $WC/dist and one library per kit. WORK=... WC=... dist.sh
set -euo pipefail
cd "$(dirname "$0")"; out=../../compiler
../runtimes/setup.sh "$WORK"
for k in pico{,-tasking,-embedded} uno esp32c3{,-tasking,-embedded}; do node ../runtimes/pack.mjs $k "$WC/dist" "$WC/dist/$k.pack.gz"; cp "$WC/dist/$k.pack.gz" $out/; done
cp "$WC"/dist/{gnat1,gnatbind}.wasm.gz $out/
node ../../tools/build-runtimes.mjs     # what the IDE says about the runtimes
