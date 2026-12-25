#!/bin/bash
# SPDX-License-Identifier: AGPL-3.0-or-later
# What the page loads: board libraries and the sample programs next to the compiler. WORK=... WC=... dist.sh
set -euo pipefail
cd "$(dirname "$0")"
for b in pico uno; do node pack.mjs $b "$WC/dist" "$WC/dist/$b.pack.gz"; done
python3 - "$WC/dist/samples.json" <<'P'
import json, os, sys
root, out = '../../data/projects', {}
read = lambda d: {f: open(f'{d}/{f}').read() for f in sorted(os.listdir(d))}
for p in ('blink', 'climate_station'):
    out[p] = {'src': read(f'{root}/{p}/src'), 'boards': {b: read(f'{root}/{p}/boards/{b}') for b in ('pico', 'uno')}}
json.dump(out, open(sys.argv[1], 'w'))
P
ln -sfn "$WC/dist" web/dist
