#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches Libadalang and what it needs, builds $LAL/lal.wasm.
# Usage: WORK=... LAL=... setup.sh      WORK is the folder of ../native-compiler/setup.sh, after ../browser-compiler/setup.sh; LAL is a folder for this experiment (250 MB).
#   LLVM_GNAT, WASI_SDK, WASM_OPT and GNAT_SRC override where the tools and GNAT's library sources are.
# Needs git, curl, python3 and 1.3 GB of memory for each job (JOBS, 2); 4 minutes with two.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); WORK=${WORK:-}; mkdir -p "$LAL/src"; export LAL=$(cd "$LAL" && pwd)
export LLVM_GNAT=${LLVM_GNAT:-$WORK/tc/llvm} WASI_SDK=${WASI_SDK:-$WORK/browser/sdk} WASM_OPT=${WASM_OPT:-$WORK/browser/binaryen/bin/wasm-opt} GNAT_SRC=${GNAT_SRC:-$LAL/src/gcc/gcc/ada/libgnat}
for f in "$LLVM_GNAT/bin/llvm-gcc" "$WASI_SDK/bin/clang" "$WASM_OPT"; do [ -e "$f" ] || { echo "missing: $f"; exit 1; }; done
cd "$LAL/src"; gh=https://github.com
# repository, commit, folder, options, what to check out: always that commit, whatever the branch says by now
get() {
  [ -d "$3" ] && return
  git init -q "$3.part"; git -C "$3.part" remote add origin "$gh/$1"; [ -z "${4:-}" ] || git -C "$3.part" sparse-checkout set "$4"
  git -C "$3.part" fetch -q --depth 1 --filter=blob:none origin "$2"; git -C "$3.part" -c advice.detachedHead=false checkout -q FETCH_HEAD; mv "$3.part" "$3"
}
# The generated sources are only in the release. It is version 27.0.0; the others are from their branches release/27.0.
if [ ! -d libadalang ]; then
  curl -sSfL --retry 3 -o libadalang.tar.gz $gh/AdaCore/libadalang/releases/download/v27.0.0/libadalang-27.0.0.tar.gz
  echo "50e8b5b70328f67e008ab1cfd7ca95c93b6f754db29239636804882e33297a34  libadalang.tar.gz" | sha256sum -c --quiet -
  mkdir libadalang.part; tar -xzf libadalang.tar.gz -C libadalang.part --strip-components=1; mv libadalang.part libadalang; rm libadalang.tar.gz
fi
get AdaCore/langkit c5efc42174b3f7a6637f77a388cfe5b6280abd6e langkit
get AdaCore/gnatcoll-core 0ae0fc075a050a84b32e0d25c59d6ad3f7999447 gnatcoll-core
get AdaCore/gnatcoll-bindings e3c51c1688f5b902306a6afea22d2955239f47a0 gnatcoll-bindings
get AdaCore/adasat 5d8866bc4547373ff36e461f6d179568fd74b524 adasat
get gcc-mirror/gcc 6afcc4f6da931eb93f3ab001a0dd9650ea71d1ea gcc gcc/ada/libgnat      # tag releases/gcc-16.1.0
get gmp-mirror/gmp 4b3b66d3328e390af894b97e0438aed90c3305be gmp mini-gmp
python3 "$HERE/build.py" lal -j "${JOBS:-2}"
