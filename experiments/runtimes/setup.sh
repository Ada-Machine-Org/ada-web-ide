#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches the runtimes of ada-machine, branch rts. Usage: setup.sh WORK-FOLDER      the folder of ../native-compiler/setup.sh
set -eu
commit=f7644bc16d7c7c4b6431da19d472782d5e3ba95c; cd "$1"
if [ "$(git -C runtimes rev-parse HEAD 2> /dev/null)" != $commit ]; then
  [ -d runtimes ] || git init -q runtimes
  git -C runtimes fetch -q --depth 1 https://github.com/Ada-Machine-Org/ada-machine $commit; git -C runtimes -c advice.detachedHead=false checkout -q $commit
fi
changed=$(git -C runtimes status --porcelain -- runtimes); [ -z "$changed" ] || { echo "changed in $1/runtimes, but the packs need the sources as published:"; echo "$changed"; exit 1; } >&2
echo "ready: the runtimes of ada-machine $commit"
