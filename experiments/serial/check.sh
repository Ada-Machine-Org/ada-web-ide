#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Uploads programs to an Uno in simavr with its real bootloaders, and reads what programs for the Uno and the Pico report, with the code of the page.
# Usage: WORK=<folder of experiments/native-compiler/setup.sh> check.sh      after native-compiler/check.sh, which builds the images
# IMAGES and KIND name other images: $IMAGES/<program>-<board>-$KIND/main.hex or main.elf. OUT is the folder for what is built here.
set -euo pipefail
cd "$(dirname "$0")"; OUT=${OUT:-$WORK/serial} IMAGES=${IMAGES:-$WORK/out} KIND=${KIND:-llvm-small} AVR=$WORK/ada-machine/ada-machine-spikes/sim/avr; mkdir -p "$OUT"
get() { [ -e "$OUT/$1" ] || curl -sSfL -o "$OUT/$1" "https://raw.githubusercontent.com/$2"; echo "$3  $OUT/$1" | sha256sum -c --quiet; }
A=arduino/ArduinoCore-avr/11b9130371e8447920edb65a75706a6c951e51fc/bootloaders
get optiboot-uno.hex $A/optiboot/optiboot_atmega328.hex 3fe5f1e25110ba20ca8ec7b520c1146417bcf864c80ebd960edeb16efa5b9a61
get atmegaboot.hex $A/atmega/ATmegaBOOT_168_atmega328.hex 947270356140fc43db70e0bf86dee020df5f2117d8fc0c303fbae76dff957876
get optiboot-new.hex Optiboot/optiboot/e363ecbe2b6542b5db5b4209589f274c87d833a7/optiboot/bootloaders/optiboot/optiboot_atmega328.hex 4e9e94bce398b931fbb4d4f0d1269bc2ae66c6bb3393956297de3e3da082cbc7
gcc -O2 -Wall -Wextra "-I$WORK/sim/include/simavr" "-I$AVR" -o "$OUT/uno-board" uno-board.c "$AVR/bme280_model.c" "$WORK/sim/lib/libsimavr.a" -lelf -lm -lpthread
uno() { echo "$1, $2${4:+, $4}"; WORK=$OUT node uno.mjs "$OUT/$1.hex" "$IMAGES/$2-uno-$KIND/main.hex" "$3" ${4:-} 2>&1 | grep -v ihex || echo "FAIL "; }
for b in optiboot-uno optiboot-new atmegaboot; do uno $b climate_station 4; uno $b blink 3; uno $b climate_station 3 noise; uno $b climate_station 3 broken; done | tee "$OUT/uno.txt"
echo "climate_station on the Pico"; node ../native-compiler/run-pico.mjs "$IMAGES/climate_station-pico-$KIND/main.elf" "$OUT/pico.bin" 0x60 5; node pico-log.mjs "$OUT/pico.bin" | tee -a "$OUT/uno.txt"
! grep -q FAIL "$OUT/uno.txt"
