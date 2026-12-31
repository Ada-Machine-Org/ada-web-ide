#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Runs an image as ada-machine's tools/rts.py does, and compares what it wrote to the console with what the test expects.

    simulate.py RUNTIMES LEAF TEST IMAGE.elf      RUNTIMES: folder "runtimes" of ada-machine, branch rts
"""
import os
import re
import signal
import sys
import tomllib

root, leaf, test, elf = sys.argv[1:]
# Stopped from outside, it ends its simulator too
signal.signal(signal.SIGTERM, lambda *_: sys.exit('took too long'))
sys.path.insert(0, f'{root}/tools')
import simulate  # noqa: E402

family = re.sub('^(light_tasking|light|embedded)_', '', leaf)
spec = tomllib.load(open(f'{root}/tests/{test}/test.toml', 'rb'))
simulator = tomllib.load(open(f'{root}/families/{family}.toml', 'rb'))['simulator']
# QEMU and simavr need an installation. The simulator that ada-machine brings along for AVR does not.
if family == 'avr':
    os.environ['RTS_SIMULATOR'] = 'avr'
# The settings that the simulators ask for, as the IDE builds the runtimes
settings = {'XOSC_Hz': 12_000_000, 'SYSCLK_MHz': 0, 'Device': 'atmega328p', 'Memory': 'ram'}
result = simulate.run(elf, simulator, settings, spec, spec.get('timeout', 20))
if 'skip' in result:
    sys.exit(f'not simulated: {result["skip"]}')
text = result['console']
bad = [f'missing: {e}' for e in spec.get('expect', []) if not re.search(e, text, re.M)]
bad += [f'unwanted: {e}' for e in spec.get('refuse', []) if re.search(e, text, re.M)]
print(len(re.findall('^ok ', text, re.M)))
if bad:
    sys.exit('; '.join(bad) + '\n' + text)
