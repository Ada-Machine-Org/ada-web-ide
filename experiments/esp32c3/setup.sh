#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches Espressif's QEMU (x86-64 Linux), which runs the boot ROM of the ESP32-C3.
# Usage: setup.sh WORK-FOLDER      QEMU also needs the system's libslirp, libpixman and libglib.
set -eu
mkdir -p "$1/dl"; work=$(cd "$1" && pwd); cd "$work/dl"
if [ ! -d ../qemu-esp ]; then
  f=qemu-riscv32-softmmu-esp_develop_9.2.2_20260417-x86_64-linux-gnu.tar.xz
  [ -f $f ] || curl -sSfL --retry 3 -o $f https://github.com/espressif/qemu/releases/download/esp-develop-9.2.2-20260417/$f
  echo "547f03e04701a92cbb699f7f7d015adc1f5b5ef93cbb94c0dd9b7107e2d84e77  $f" | sha256sum -c --quiet -
  rm -rf ../qemu-esp.part; mkdir ../qemu-esp.part; tar -xJf $f -C ../qemu-esp.part --strip-components=1; mv ../qemu-esp.part ../qemu-esp
fi
echo "ready: QEMU=$work/qemu-esp/bin/qemu-system-riscv32 node check.mjs"
