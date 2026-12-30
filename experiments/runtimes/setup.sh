#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Fetches the runtimes of ada-machine, branch rts. Usage: setup.sh WORK-FOLDER      the folder of ../native-compiler/setup.sh
set -eu
commit=2f81bf7eb37f106f1bdae275a69b2b73611e0676; cd "$1"
if [ "$(git -C runtimes rev-parse HEAD 2> /dev/null)" != $commit ]; then
  [ -d runtimes ] || git init -q runtimes
  git -C runtimes fetch -q --depth 1 https://github.com/Ada-Machine-Org/ada-machine $commit; git -C runtimes -c advice.detachedHead=false checkout -q $commit
fi
echo "ready: the runtimes of ada-machine $commit"
