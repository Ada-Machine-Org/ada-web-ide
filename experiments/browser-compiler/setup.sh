#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds the compiler for the browser: sources, LLVM as WebAssembly, GNAT-LLVM's front end, binder, linker, one library per board.
# Usage: WORK=... setup.sh      WORK is the folder of ../native-compiler/setup.sh after its check.sh; everything is built in $WORK/browser. At the end dist.sh replaces the files in compiler/ of this repository.
# Needs cmake, ninja, clang, python3, node 22, 12 GB of disk, 8 GB of memory; about an hour on four cores. Each step is skipped if it is done.
set -euo pipefail
export HERE=$(cd "$(dirname "$0")" && pwd) WORK=$(cd "$WORK" && pwd); export WC=$WORK/browser; mkdir -p "$WC/log" "$WC/dist"; cd "$WC"; gh=https://github.com
get() { [ -d "$4" ] || { git -c advice.detachedHead=false clone -q --depth 1 -b "$2" ${5:-} $gh/$1 "$4.part"; [ "$(git -C "$4.part" rev-parse HEAD)" = "$3" ] || { echo "$1 $2 has moved"; exit 1; }; mv "$4.part" "$4"; }; }
sum() { [ -f "$2" ] || curl -sSfL --retry 3 -o "$2" "$3"; echo "$1  $2" | sha256sum -c --quiet -; }

# ---- sources ----
if [ ! -f sources.done ]; then
  get YoWASP/llvm-project 'llvmorg-21.1.4+wasm' c37f6c36d202f1454181a98a68fda9fb44b45671 llvm & a=$!
  get AdaCore/llvm-bindings llvm-21 1d30e6a8575f82bedb114e469b42cab63b69c8f1 llvm-bindings & b=$!
  get ovenpasta/gnat-llvm v16.1.5 66cf659c235f6425893dad19ab10404c56b7328d gnl & c=$!
  get gcc-mirror/gcc releases/gcc-16.1.0 6afcc4f6da931eb93f3ab001a0dd9650ea71d1ea gcc "--filter=blob:none --sparse" & d=$!
  for p in $a $b $c $d; do wait $p; done
  git -C gcc sparse-checkout set gcc/ada
  for p in repinfo-accessors allow-reraise-no-propagation wasm-eh-raise-gcc configurable-rts-library-finalization; do git -C gcc apply "$WC/gnl/llvm-interface/patches/gcc-16-$p.patch"; done
  git -C gcc apply "$HERE/patches/gcc-no-east-asian-encodings.patch"; git -C gnl apply "$HERE/patches/gnat-llvm.patch"; git -C llvm apply "$HERE/patches/llvm-avr-dynamic-alloca.patch"
  touch sources.done
fi
sum 87d1d1a2879d139cdc624b968efad3d4a97b8078cdff95e63ac88ecafd1a0171 wasi-sdk.tar.gz $gh/WebAssembly/wasi-sdk/releases/download/wasi-sdk-29/wasi-sdk-29.0-x86_64-linux.tar.gz
sum 0290c3779fedf592b8da0ded3032ff55c41a2b7bfa2d6bf7b7bac6f0e6e28963 binaryen.tar.gz $gh/WebAssembly/binaryen/releases/download/version_124/binaryen-version_124-x86_64-linux.tar.gz
for x in wasi-sdk:sdk binaryen:binaryen; do [ -d ${x#*:} ] || { mkdir ${x#*:}; tar -xzf ${x%:*}.tar.gz -C ${x#*:} --strip-components=1; }; done

# ---- LLVM: table generators for this machine, libraries for WebAssembly ----
common="-DCMAKE_BUILD_TYPE=MinSizeRel -DLLVM_ENABLE_ASSERTIONS=OFF -DLLVM_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_BENCHMARKS=OFF -DLLVM_INCLUDE_EXAMPLES=OFF -DLLVM_INCLUDE_DOCS=OFF -DLLVM_ENABLE_ZLIB=OFF -DLLVM_ENABLE_ZSTD=OFF -DLLVM_ENABLE_LIBXML2=OFF -DLLVM_ENABLE_LIBEDIT=OFF -DCLANG_ENABLE_STATIC_ANALYZER=OFF -DCLANG_INCLUDE_TESTS=OFF -DLLVM_INCLUDE_RUNTIMES=OFF"
[ -f nat/build.ninja ] || cmake -G Ninja -B nat -S llvm/llvm $common -DLLVM_TARGETS_TO_BUILD=ARM -DLLVM_ENABLE_PROJECTS=clang -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ > log/nat-configure.txt
ninja -C nat llvm-min-tblgen llvm-tblgen clang-tblgen > log/nat.txt
[ -f lw/build.ninja ] || cmake -G Ninja -B lw -S llvm/llvm $common -DCMAKE_TOOLCHAIN_FILE="$HERE/wasi.cmake" -DLLVM_NATIVE_TOOL_DIR="$WC/nat/bin" -DLLVM_ENABLE_PROJECTS="clang;lld" -DLLVM_TARGETS_TO_BUILD="ARM;AVR;RISCV" -DLLVM_DEFAULT_TARGET_TRIPLE=thumbv6m-none-eabi \
  -DLLVM_ENABLE_THREADS=OFF -DLLVM_ENABLE_PIC=OFF -DLLVM_BUILD_STATIC=ON -DLLVM_BUILD_TOOLS=OFF -DLLVM_INCLUDE_UTILS=OFF -DCLANG_BUILD_TOOLS=OFF -DLLD_BUILD_TOOLS=OFF -DLLVM_TOOL_LTO_BUILD=OFF -DLLVM_TOOL_GOLD_BUILD=OFF > log/llvm-configure.txt
ninja -C lw clang-tablegen-targets lib/libLLVM{LTO,Passes,ARMCodeGen,ARMAsmParser,AVRCodeGen,AVRAsmParser,RISCVCodeGen,RISCVAsmParser}.a lib/libclangBasic.a lib/liblld{ELF,Common}.a > log/llvm.txt

# ---- GNAT ----
[ -f gnl/llvm-interface/obj/sinfo-nodes.ads ] || "$HERE/generate.sh" > log/generate.txt
python3 "$HERE/build.py" | tee log/build.txt

# ---- one library per board and runtime ----
[ "${1:-}" = --compiler-only ] || "$HERE/dist.sh"
