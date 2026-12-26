#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# Builds every program with GCC and with GNAT-LLVM and runs it in an emulator. WORK=... check.sh
cd "$(dirname "$0")"; export WORK; spikes=$WORK/ada-machine/ada-machine-spikes
size() { sed -n 's/^flash \([0-9]*\) bytes, RAM \([0-9]*\).*/flash \1, RAM \2/p' "$1"; }
serial() { # target image out chip-id seconds
  if [ "$1" = pico ]; then node run-pico.mjs "$2" "$3" "$4" "$5" 2> "$3.log"
  else $spikes/sim/avr/avr_harness --bus "${1#uno-}" --chip-id "$4" --out "$3" "$2" > "$3.log" 2>&1; fi; }
one() { # program target compiler mode
  local n=$1-$2-$3-$4 o=$WORK/out/$1-$2-$3-$4 r= ; python3 build.py "$@" > "$WORK/$n.txt" 2>&1 || { echo "FAIL  $n: build, see $WORK/$n.txt"; return; }
  if [ "$1" = spike ]; then
    for id in 0x60 0x58; do [ $id = 0x60 ] && want=PASS || want='FAIL INIT-WRONG_CHIP_ID'
      serial "$2" "$o/main.elf" "$o/$id.bin" $id 10; python3 $spikes/sim/rp2040/check_capture.py "$o/$id.bin" "$want" > "$o/$id.txt" 2>&1 || r="$r chip id $id"; done
  elif [ "$1" = blink ]; then
    if [ "$2" = pico ]; then node run-pico.mjs "$o/main.elf" "$o/serial" 0x60 5 2> "$o/led"; else "$WORK/uno-led" "$o/main.elf" 5 > "$o/led" 2>&1; fi
    c=$(grep -oE '[0-9]+ LED' "$o/led" | cut -d' ' -f1); [ "${c:-0}" -ge 3 ] || r=" LED changed ${c:-0} times"; r2=", $c LED changes in 5 s"
    if [ "$1$2" = blinkuno ]; then grep -qE "^on for (49|50)[0-9]\." "$o/led" || r=" $(grep "^on for" "$o/led"), not 500 ms"; fi
  else serial "${2/%uno/uno-i2c}" "$o/main.elf" "$o/serial.bin" 0x60 5; r2=", $(stat -c %s "$o/serial.bin") bytes sent"; fi
  grep -qs "used while held in reset" "$o"/*.log "$o/led" && r="$r, a peripheral was used while held in reset"
  [ -z "$r" ] && echo "ok    $n: $(size "$WORK/$n.txt")$r2" || echo "FAIL  $n:$r"; }
export -f one serial size; export spikes; mkdir -p "$WORK/out"
{ for t in pico uno-spi uno-i2c; do echo spike $t gcc gcc; for m in small lto sect; do echo spike $t llvm $m; done; done
  for p in blink climate_station; do for t in pico uno; do echo $p $t gcc gcc; echo $p $t llvm small; done; done; } | xargs -P "$(nproc)" -L1 bash -c 'one "$@"' _ | sort -k2 | tee "$WORK/result.txt"
# the climate sample measures for ever: what both images send has to be the same as far as the shorter one got
for t in pico uno; do a=$WORK/out/climate_station-$t-gcc-gcc/serial.bin b=$WORK/out/climate_station-$t-llvm-small/serial.bin
  n=$(stat -c %s "$a" "$b" | sort -n | head -1); [ "$n" -ge 14 ] && cmp -n "$n" "$a" "$b" && echo "ok    climate_station-$t: first $n bytes the same with both compilers" || echo "FAIL  climate_station-$t: serial data"; done | tee -a "$WORK/result.txt"
! grep -q FAIL "$WORK/result.txt"
