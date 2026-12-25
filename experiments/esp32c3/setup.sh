#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches what this experiment needs beyond ../native-compiler/setup.sh: the RISC-V runtime and libgcc, and Espressif's QEMU (x86-64 Linux).
# Usage: setup.sh WORK-FOLDER      the folder of ../native-compiler/setup.sh. QEMU also needs the system's libslirp, libpixman and libglib.
set -eu
mkdir -p "$1/dl" "$1/tc"; work=$(cd "$1" && pwd); cd "$work/dl"; gh=https://github.com
sum() { [ -f "$2" ] || curl -sSfL --retry 3 -o "$2" "$3"; echo "$1  $2" | sha256sum -c --quiet -; }
if [ ! -d ../tc/riscv ]; then
  f=gnat-riscv64-elf-linux64-x86_64-16.1.0-1; sum 01cb5e97d6b51ed21f677912bc09bd6caca430515d09c8feda171c17b4fa95db $f.tar.gz $gh/alire-project/GNAT-FSF-builds/releases/download/gnat-16.1.0-1/$f.tar.gz
  rm -rf ../tc/riscv.part; mkdir ../tc/riscv.part; tar -xzf $f.tar.gz -C ../tc/riscv.part --strip-components=1 --wildcards '*/riscv64-elf/lib/gnat/light-rv32im/*' '*/rv32im/ilp32/libgcc.a'; mv ../tc/riscv.part ../tc/riscv
fi
if [ ! -d ../qemu-esp ]; then
  f=qemu-riscv32-softmmu-esp_develop_9.2.2_20250817-x86_64-linux-gnu.tar.xz; sum 373b37a68bae3ef441ead24a7bfc950fcbfc274cbdd2b628fc6915f179eb1d8e $f $gh/espressif/qemu/releases/download/esp-develop-9.2.2-20250817/$f
  rm -rf ../qemu-esp.part; mkdir ../qemu-esp.part; tar -xJf $f -C ../qemu-esp.part --strip-components=1; mv ../qemu-esp.part ../qemu-esp
fi
echo "ready: QEMU=$work/qemu-esp/bin/qemu-system-riscv32 node check.mjs"
