#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Puts what the IDE loads into compiler/: the compiler from $WC/dist and one library per kit. WORK=... WC=... dist.sh
set -euo pipefail
cd "$(dirname "$0")"; out=../../compiler
if [ ! -d "$WORK/tasking" ]; then       # the tasking runtime for the Pico; not needed by the native experiment
  mkdir "$WORK/tasking.part"; (cd "$WORK/tasking.part" && ALIRE_SETTINGS_DIR=$WORK/alire "$WORK/tc/alr/bin/alr" -n get light_tasking_rp2040=16.1.0); mv "$WORK/tasking.part" "$WORK/tasking"
fi
for k in pico pico-tasking uno; do node pack.mjs $k "$WC/dist" "$WC/dist/$k.pack.gz"; done
cp "$WC"/dist/{gnat1.wasm,gnatbind.wasm,pico.pack,pico-tasking.pack,uno.pack}.gz $out/
