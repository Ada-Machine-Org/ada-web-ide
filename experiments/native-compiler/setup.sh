#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches compilers, runtimes and emulators into a work folder (about 1.5 GB of downloads, x86-64 Linux).
# Usage: setup.sh WORK-FOLDER      Needs git, curl, unzip, make, cc, python3, node, npm and libelf's headers.
set -eu
here=$(cd "$(dirname "$0")" && pwd); mkdir -p "$1/dl" "$1/tc"; work=$(cd "$1" && pwd); cd "$work/dl"
gh=https://github.com; fsf=$gh/alire-project/GNAT-FSF-builds/releases/download
fetch() { # folder, sha256, address
  f=${3##*/}; [ -f "$f" ] || curl -sSfL --retry 3 -o "$f" "$3"; echo "$2  $f" | sha256sum -c --quiet -; [ -n "$1" ] || return 0; [ -d "../tc/$1" ] && return 0
  mkdir "../tc/$1"; case $f in *.zip) unzip -q "$f" -d "../tc/$1";; *) tar -xzf "$f" -C "../tc/$1" --strip-components=1;; esac
}
fetch llvm 6d40dfb174377fd0e982a880e25834a57fb6b9678241aea31f153323909510cc $gh/ovenpasta/gnat-llvm/releases/download/v16.1.5/gnat_llvm-16.1.5-x86_64-linux.tar.gz & a=$!
fetch arm 9e6bb6696de1b84e26a3fbeebd67d5e7c9aad28a6bdee4cb8e59328b6fd99078 $fsf/gnat-16.1.0-1/gnat-arm-elf-linux64-x86_64-16.1.0-1.tar.gz & b=$!
fetch avr 3d1bc9d2961f01b194f42e275e7a396fdc3f2ce408bf3f9a7b122c0f5b669310 $fsf/gnat-15.3.0-1/gnat-avr-elf-linux64-x86_64-15.3.0-1.tar.gz & c=$!
fetch alr e3b32cb0afe981b23d1a68da77452cf81ee1d82de8ebaf01c5e233be8b463fbe $gh/alire-project/alire/releases/download/v2.1.0/alr-2.1.0-bin-x86_64-linux.zip & d=$!
fetch "" 53b2723b590207c678c5a52c095e9150d2afa60e7f66a1c26d188ff59d29c778 $gh/raspberrypi/pico-bootrom-rp2040/releases/download/b1/b1.elf & e=$!
for p in $a $b $c $d $e; do wait $p; done
cd "$work"
[ -d ada-machine ] || { git clone -q $gh/Ada-Machine-Org/ada-machine ada-machine; git -C ada-machine checkout -q b2f28cf; git -C ada-machine apply "$here/rp2040-gpio-reset.patch" "$here/atmega328p-delays.patch" "$here/bme280-pressure.patch"; }      # without them no LED blinks on a real Pico, delays on the Uno take 4.75 times as long, and its air pressures are wrong
[ -d simavr ] || git clone -q -c advice.detachedHead=false --depth 1 -b v1.7 $gh/buserror/simavr simavr
make -C simavr/simavr install RELEASE=1 DESTDIR="$work/sim" PREFIX="$work/sim" AVR_ROOT="$work/tc/avr/avr" > simavr.log 2>&1
mkdir -p rp && cd rp && { [ -f package.json ] || npm init -y > /dev/null; } && npm install --silent --save-exact rp2040js@1.4.4
cd "$work" && make -s -C ada-machine/ada-machine-spikes/sim/avr avr_harness SIMAVR_PREFIX="$work/sim"
cc -O2 -o uno-led "$here/uno-led.c" -Isim/include/simavr sim/lib/libsimavr.a -lelf -lm
# ada-machine's own GCC build: writes the crates' and runtimes' configuration, which our build uses too
export ALIRE_SETTINGS_DIR="$work/alire" PATH="$work/tc/alr/bin:$PATH"
alr -n toolchain --select gnat_native=16.1.0 gprbuild=26.0.1 > alr.log 2>&1
make -C ada-machine/ada-machine-spikes cross-test ALR="alr -n" > cross.log 2>&1
echo "ready: WORK=$work $here/check.sh"
