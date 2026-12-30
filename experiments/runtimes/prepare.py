#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Takes one runtime of ada-machine apart for pack.mjs.

    prepare.py RUNTIMES LEAF OUT        RUNTIMES: folder runtimes/ of ada-machine, LEAF: a folder of leaves/

The project files of the runtime decide which sources belong to it and how each is compiled. GPRbuild runs them; clang
compiles the C and assembler parts, and what GPRbuild asks of the Ada compiler is written down instead (./llvm-gcc), for
the compiler of the IDE. PATH has to have gprbuild and the tools of GNAT-LLVM, with ./llvm-gcc in place of its own.

    OUT/rts/      Ada sources, each from the first folder that has it
    OUT/obj/      objects of clang
    OUT/ld/       linker scripts
    OUT/rts.json  { "units": { file: [library, switches ...] }, "defsyms": [...], "scripts": [...] }
"""
import json, os, re, shutil, subprocess, sys

runtimes, leaf, out = os.path.abspath(sys.argv[1]), sys.argv[2], os.path.abspath(sys.argv[3])
sys.dont_write_bytecode = True
sys.path.insert(0, runtimes + '/tools')
import rts                                                  # what Alire does before a build: configuration, search path

work, log = out + '/work', out + '/ada.log'
shutil.rmtree(out, ignore_errors=True)
for folder in ('work', 'rts', 'obj', 'ld'):
    os.makedirs(f'{out}/{folder}')
env, variables = rts.prepare(leaf, {}, work)
main = 'ravenscar_build' if os.path.exists(work + '/ravenscar_build.gpr') else 'runtime_build'
open(log, 'w').close()
run = subprocess.run(['gprbuild', '-p', '-c', '-k', '-j4', '--target=llvm', '-P', f'{work}/{main}.gpr'],
                     env=dict(env, ADA_LOG=log), stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
failed = [f for f in re.findall(r'compilation of (\S+) failed', run.stdout) if not f.endswith(('.ads', '.adb'))]
if failed or 'compilation phase failed' not in run.stdout:   # the Ada units have to fail, and nothing else
    sys.exit(f'{leaf}: {failed or run.stdout[-3000:]}')

units, of_project = {}, re.compile(r'-gnat(A$|ec=|em=)|--|-c$|-x$|ada$|-nostdinc$|-m|-g$|-f(function|data)-sections$')
for line in open(log):
    folder, *args, source = line.rstrip('\n').split('\t')
    units[os.path.basename(source)] = [os.path.basename(folder)] + [a for a in args if not of_project.match(a)]
for library in sorted(os.listdir(work + '/obj')):
    for f in os.listdir(f'{work}/obj/{library}'):
        if f.endswith('.o'):
            shutil.copy(f'{work}/obj/{library}/{f}', f'{out}/obj/{f}')

for folder in open(work + '/ada_source_path').read().split('\n'):
    folder = os.path.join(work, folder)
    for f in os.listdir(folder) if folder != work + '/' else ():
        if f.endswith(('.ads', '.adb')) and not os.path.exists(f'{out}/rts/{f}'):
            shutil.copy(f'{folder}/{f}', f'{out}/rts/{f}')

options = open(work + '/target_options.gpr').read()
for crate, folder in re.findall(r'"-L"\s*&\s*(\w+)\.Dir\s*&\s*"([^"]+)"', options):
    for f in os.listdir(f'{runtimes}/{crate.lower()}/{folder}'):
        if f.endswith('.ld') and not os.path.exists(f'{out}/ld/{f}'):
            shutil.copy(f'{runtimes}/{crate.lower()}/{folder}/{f}', f'{out}/ld/{f}')


def value(expression):
    """Of "--defsym=__flash_size=" & Light_Rp2040_Config.Flash_KB & "K" """
    text = ''
    for literal, setting, name in re.findall(r'"([^"]*)"|\w+_Config\.(\w+)|(\w+)', expression):
        text += literal if literal or not (setting or name) else str(variables[setting][1]) if setting else choice(name)
    return text


def choice(name):
    """A variable that a case statement sets, as the defaults of the settings have it"""
    for setting, body in re.findall(r'case \w+_Config\.(\w+) is(.*?)end case;', options, re.S):
        for when, chosen in re.findall(rf'when "(\w+)" =>\s*{name} := "([^"]+)";', body):
            if when == variables[setting][1]:
                return chosen
    return re.search(rf'\b{name} := "([^"]+)";', options)[1]


linker = re.search(r'Linker_Switches :=(.*?);', options, re.S)[1]
defsyms = [value(x) for x in re.findall(r'"-Wl,(?=--defsym)[^,)]*', linker)]
scripts = [value(x) for x in re.findall(r'"-Wl,-T,[^,)"]*"[^,)]*|"-Wl,-T,"[^,)]*', linker)]
clean = lambda x: x.replace('-Wl,', '').replace('-T,', '')
json.dump({'units': units, 'defsyms': [clean(x) for x in defsyms], 'scripts': [clean(x) for x in scripts]},
          open(out + '/rts.json', 'w'), indent=1)
shutil.rmtree(work)
os.remove(log)
print(f'{leaf}: {len(units)} Ada units, {len(os.listdir(out + "/obj"))} objects, {len(os.listdir(out + "/rts"))} sources')
