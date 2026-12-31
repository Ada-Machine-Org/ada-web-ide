#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Compiles the Ada modules in ada/ to WebAssembly, into wasm/. Each folder of ada/ except common is a module; its main package has the folder's name.
# A file "uses" in a folder names units of other modules that this one contains too, such as language/tokens.
# Usage: WORK=... tools/build-ada.sh [module...]      WORK is the folder of experiments/browser-compiler/setup.sh, whose GNAT-LLVM and wasi-sdk are used.
#   LLVM_GNAT, WASI_SDK and WASM_OPT override where they are. OBJ is the folder for object files.
set -euo pipefail
cd "$(dirname "$0")/.."; ROOT=$PWD; WORK=${WORK:-}
TC=${LLVM_GNAT:-$WORK/browser/gnat} SDK=${WASI_SDK:-$WORK/browser/sdk} OPT=${WASM_OPT:-$WORK/browser/binaryen/bin/wasm-opt} OBJ=${OBJ:-${TMPDIR:-/tmp}/build-ada-$(id -u)}
RTS=$TC/lib/gnat-llvm/wasm32/rts-wasm-wasi-eh; for f in "$RTS" "$SDK/bin/clang" "$OPT"; do [ -e "$f" ] || { echo "missing: $f (see experiments/browser-compiler/setup.sh)"; exit 1; }; done
export PATH=$TC/bin:$PATH GNAT_LLVM_PREFIX=$TC
[ $# -gt 0 ] || set -- $(cd ada; ls -d */ | tr -d / | grep -v '^common$')
one() {
  local m=$1 o=$OBJ/$1; mkdir -p "$o" "$ROOT/wasm"; cd "$o"; rm -f ./*.ali ./*.o b__*
  gcc() { llvm-gcc --target=wasm32-wasip1 "--RTS=$RTS" -c "$@"; }
  local more=() shared="" units u; for u in $(cat "$ROOT/ada/$m/uses" 2>/dev/null); do shared+=" $(cd "$ROOT"; ls "ada/$u".ad[bs])"; more+=("-aI$ROOT/ada/${u%/*}"); done
  # shellcheck disable=SC2086
  units=$(cd "$ROOT"; ls ada/common/*.ad[bs] "ada/$m"/*.ad[bs] $shared | awk '{ b = $0; sub(/\.ad[bs]$/, "", b); if (!(b in s) || /b$/) s[b] = $0 } END { for (b in s) print s[b] }' | sort)
  # A spec without a body is compiled itself. The folder's path must not get into the object files.
  # Each file says itself which version of Ada it needs, and proved bodies switch their run-time checks off: tools/ada-rules.mjs.
  # Bodies declared "separate" have no unit of their own.
  for u in $units; do grep -qi '^separate *(' "$ROOT/$u" || echo "$u"; done | (cd "$ROOT"; xargs -P "${JOBS:-2}" -I{} sh -c 'llvm-gcc --target=wasm32-wasip1 "--RTS=$1" -c -O2 -gnatwa -gnatwe -gnatVa -gnatW8 -gnato -Iada/common "-Iada/$2" $5 "$3" -o "$4/$(basename "${3%.*}").o"' _ "$RTS" "$m" {} "$o" "${more[*]/#-aI$ROOT\//-I}")
  llvm-gnatbind -n "--RTS=$RTS" "-aI$ROOT/ada/common" "-aI$ROOT/ada/$m" "${more[@]}" "$m.ali" -o "b__$m.adb"; gcc -gnatA -gnatws "b__$m.adb"
  # only what the binder found to be needed
  local objs; objs=$(sed -n 's/^ *-- *\.\{0,1\}\/*\(.*\.o\)$/\1/p' "b__$m.adb" | xargs -n1 basename | sort -u)
  [ -n "$objs" ] || objs=$(ls ./*.o | grep -v b__)
  "$SDK/bin/clang" --target=wasm32-wasip1 "--sysroot=$SDK/share/wasi-sysroot" -mexec-model=reactor -o "$m.wasm" "b__$m.o" $objs "$RTS/adalib/libgnat.a" -lwasi-emulated-signal -lwasi-emulated-getpid -lwasi-emulated-process-clocks -lwasi-emulated-mman \
    -Wl,--gc-sections,--strip-debug,--stack-first,-z,stack-size=1048576 $(for e in room call value_at value_length data_at data_length adainit; do echo "-Wl,--export=$e"; done)
  "$OPT" -Oz --all-features --disable-gc --disable-custom-descriptors "$m.wasm" -o "$ROOT/wasm/$m.wasm"
  echo "$m.wasm: $(($(stat -c %s "$ROOT/wasm/$m.wasm") / 1024)) KB, $(($(gzip -9c "$ROOT/wasm/$m.wasm" | wc -c) / 1024)) KB compressed"
}
for m; do (one "$m"); done
