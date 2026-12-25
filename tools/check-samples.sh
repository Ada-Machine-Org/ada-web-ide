#!/bin/sh
# SPDX-License-Identifier: AGPL-3.0-or-later
# Compile every sample project against the real Ada Machine sources with a native GNAT.
# Usage: tools/check-samples.sh <path to ada-machine checkout>
# Semantic check only (-gnatc): the register addresses are not valid on the host.
set -e
am=$(cd "$1/ada-machine-spikes" && pwd); here=$(cd "$(dirname "$0")/.." && pwd); tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/cfg"
cat > "$tmp/cfg/machine_config.ads" <<'A'
package Machine_Config with Pure is
   type Log_Level_Kind is (Error, Warning, Info, Debug, Trace);
   Log_Level : constant Log_Level_Kind := Info;
end Machine_Config;
A
cat > "$tmp/cfg/atmega328p_hal_config.ads" <<'A'
package ATmega328P_HAL_Config with Pure is
   F_CPU : constant := 16_000_000;
end ATmega328P_HAL_Config;
A
cp "$am"/avrada_rts/gnat/s-gccbui.ad? "$tmp/cfg/" 2>/dev/null || printf 'package System.GCC_Builtins is\n   procedure Sei with Import, Convention => Intrinsic, External_Name => "__builtin_avr_sei";\nend System.GCC_Builtins;\n' > "$tmp/cfg/s-gccbui.ads"
# GNAT 13 (Debian/Ubuntu) rejects some of the HALs' SPARK Global contracts that GNAT 15 accepts,
# so the check runs on a copy with SPARK_Mode switched off. Ada legality is unaffected.
mkdir "$tmp/am" "$tmp/projects"; cp -r "$am"/machine*/ "$am"/bme280 "$am"/rp2040_* "$am"/atmega328p_* "$am"/esp32c3_hal "$am"/esp32c3_pac "$tmp/am/"; cp "$here"/data/crates/esp32c3_hal/* "$tmp/am/esp32c3_hal/src/"; cp -r "$here"/data/projects/* "$tmp/projects/"
find "$tmp/am" "$tmp/projects" -name '*.ad[sb]' -exec perl -pi -e 's/SPARK_Mode(?!\s*(=>|\(|;))/SPARK_Mode => Off/ unless /^\s*--/' {} +
inc=$(for d in "$tmp"/am/*/src; do printf ' -I%s' "$d"; done)
fail=0
for p in "$tmp"/projects/*/; do for b in "$p"boards/*/; do
  name="$(basename "$p")/$(basename "$b")"; out="$tmp/$name"; mkdir -p "$out"
  if (cd "$out" && for f in "$p"src/*.adb "$b"board.adb; do
        gcc -c -gnatc -gnat2022 -gnatwe.u -gnatwU -gnatwI -I"$p/src" -I"$b" -I"$tmp/cfg" $inc "$f" || exit 1; done) > "$out/log" 2>&1
  then echo "ok    $name"
  else echo "FAIL  $name"; grep -E 'error|warning' "$out/log" | sed 's/^/      /' | head -${LINES_MAX:-6}; fail=1; fi
done; done; exit $fail
