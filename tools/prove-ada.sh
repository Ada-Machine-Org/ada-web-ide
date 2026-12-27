#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Proves with GNATprove that the units of ada/ marked SPARK_Mode have no run-time errors. Fails if a check is not proved,
# if something was assumed or not analysed, or if the sources break a rule of tools/ada-rules.mjs.
# Usage: tools/prove-ada.sh [module...]      only these folders of ada/, else all; needs Node and GNATprove 16.1.0 in PATH, or GNATPROVE=<its bin/gnatprove>
#   LEVEL, TIMEOUT and JOBS are GNATprove's --level, --timeout and -j. The level alone would allow a prover one second, and some need most of that:
#   on a slower machine the proof would fail. The limit costs time only where a prover gives up. OBJ is the folder for its results; what is there is used again.
set -euo pipefail
cd "$(dirname "$0")/.."; GNATPROVE=${GNATPROVE:-gnatprove} OBJ=${OBJ:-${TMPDIR:-/tmp}/prove-ada-$(id -u)}
units=$(node tools/ada-rules.mjs)
if [ $# -gt 0 ]; then
  all=$units units=
  for m in "$@"; do line=$(grep "^$m " <<<"$all") || { echo "no unit in ada/$m is marked SPARK_Mode"; exit 1; }; units+=${units:+$'\n'}$line; done
fi
[ -n "$units" ] || { echo "no unit in ada/ is marked SPARK_Mode"; exit 1; }
version=$("$GNATPROVE" --version) || { echo "missing: GNATprove 16.1.0 in PATH or GNATPROVE"; exit 1; }
version=${version%%$'\n'*}; [[ $version == *16.1.0 ]] || { echo "GNATprove 16.1.0 is needed, not $version"; exit 1; }
failed=0
while read -r module files; do
  o=$OBJ/$module; mkdir -p "$o"; o=$(cd "$o"; pwd); rm -f "$o/gnatprove/gnatprove.out"
  # Its exit code is 0 with unproved checks, so the results are read as well.
  # shellcheck disable=SC2086
  "$GNATPROVE" -P ada/prove.gpr "-XMODULE=$module" "-XOBJ=$o" "--level=${LEVEL:-1}" "--timeout=${TIMEOUT:-5}" "-j${JOBS:-0}" --output=oneline -u $files </dev/null || failed=1
  node tools/ada-rules.mjs report "$module" "$o" || failed=1
done <<<"$units"
[ $failed = 0 ] || { echo "NOT PROVED"; exit 1; }
echo "all checks proved"
