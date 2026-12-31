#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches the release of Ada Machine's GNAT-LLVM that the IDE uses, and the tools for the Ada modules of the page. Then dist.sh makes the files in compiler/ of this repository.
# Usage: WORK=... setup.sh [--tools-only]      WORK is the folder of ../native-compiler/setup.sh; everything here goes to $WORK/browser: 0.5 GB of downloads, 2 GB unpacked. For x86-64 Linux with glibc 2.39.
#   gnat    the release as a compiler for this computer, with the runtime for WebAssembly: for tools/build-ada.sh and the C parts of the boards' runtimes
#   dist    the release as WebAssembly, for the page
set -euo pipefail
mkdir -p "${WORK:?is the folder to work in}"; WORK=$(cd "$WORK" && pwd); HERE=$(cd "$(dirname "$0")" && pwd); export WORK; WC=$WORK/browser; mkdir -p "$WC/dl"; cd "$WC/dl"; gh=https://github.com
version=16.1.7+am.1; release=$gh/Ada-Machine-Org/gnat-llvm/releases/download/v${version/+/%2B}
get() {  # sha256, folder, name of the file, address
  if [ ! -f "$3" ] || ! echo "$1  $3" | sha256sum -c --quiet - 2> /dev/null; then curl -sSfL --retry 3 -o "$3" "$4"; echo "$1  $3" | sha256sum -c --quiet -; fi
  [ "$(cat "../$2/.sha256" 2> /dev/null)" = "$1" ] && return
  rm -rf "../$2.part"; mkdir "../$2.part"; tar -xzf "$3" -C "../$2.part" --strip-components=1; echo "$1" > "../$2.part/.sha256"; rm -rf "../${2:?}"; mv "../$2.part" "../$2"
}
get aecef12d398f9eaa99866846d2b3b59c8247458f9e1e4ec7bb4462206c5f3bd6 dist gnat-wasi.tar.gz "$release/gnat_llvm-${version/+/%2B}-wasm32-wasip1.tar.gz" & a=$!
get e92f10a68f58e52b4f91cd647b6f54e22fa56302d1b4768c3c66c27dd28a9378 gnat gnat-linux.tar.gz "$release/gnat_llvm-${version/+/%2B}-x86_64-linux.tar.gz" & b=$!
get 87d1d1a2879d139cdc624b968efad3d4a97b8078cdff95e63ac88ecafd1a0171 sdk wasi-sdk.tar.gz $gh/WebAssembly/wasi-sdk/releases/download/wasi-sdk-29/wasi-sdk-29.0-x86_64-linux.tar.gz & c=$!
get 0290c3779fedf592b8da0ded3032ff55c41a2b7bfa2d6bf7b7bac6f0e6e28963 binaryen binaryen.tar.gz $gh/WebAssembly/binaryen/releases/download/version_124/binaryen-version_124-x86_64-linux.tar.gz & d=$!
for p in $a $b $c $d; do wait $p; done
echo "ready: GNAT-LLVM $version"
[ "${1:-}" = --tools-only ] || "$HERE/dist.sh"
