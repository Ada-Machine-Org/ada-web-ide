#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Sources of the GNAT front end that programs write: tree nodes, names, defaults. Needs a native GNAT of the same version.
set -euo pipefail
cd "$WC/gnl/llvm-interface"; PATH=$(dirname "$(find "$WORK/alire" -path '*gnat_native_16*/bin/gnatmake' | head -1)"):$WORK/tc/llvm/bin:$PATH
ln -sfn "$WC/gcc" gcc; ln -sfn gcc/gcc/ada gnat_src; mkdir -p obj obj-tools/libgnat
for f in $(cd gnat_src; ls gen_il*.ad? xutil.ad? ./*-tmpl xoscons.adb xsnamest.adb); do cp -p "gnat_src/$f" obj-tools; done
cd obj-tools; gnatmake -q -j0 xoscons xsnamest; ./xsnamest; mv snames.ns ../obj/snames.ads; mv snames.nb ../obj/snames.adb
gnatmake -q -j0 gen_il-main.adb -I../obj -Ilibgnat; ./gen_il-main; mv nmake.ad? seinfo.ads einfo-entities.ad? sinfo-nodes.ads sinfo-nodes.adb ../obj; cd ..
./configure_default_target.sh thumbv6m-none-eabi 21.1.4
for f in $(sed -n '/^LOCAL_RT_FILES/,/^$/p' Makefile | tr -d '\\' | sed 's/LOCAL_RT_FILES=//'); do ln -sf "$PWD/gnat_src/libgnat/$f" obj/; done
printf 'package GNATLLVM.Aliasing.Params is\n   LLVM_Struct_Tag_Bug : constant Boolean := True;\nend GNATLLVM.Aliasing.Params;\n' > obj/gnatllvm-aliasing-params.ads
# what LLVM 21 has, see check_for_llvm_apis.sh
for d in SUBRANGE_TYPE ARRAY_NAME FIXED_POINT TYPE_FN_SCOPE DYNAMIC_OFFSETS MULTI_MEMBER_VARIANT; do echo "#define GNAT_LLVM_HAVE_$d"; done > obj/gnat-llvm-config.h
