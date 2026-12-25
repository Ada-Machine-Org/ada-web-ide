#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Build an Ada Machine program with GNAT-LLVM and lld, without gprbuild: one tool call per step, as a browser would do it.

  build.py PROGRAM TARGET COMPILER [MODE]

PROGRAM   spike (ada-machine's BME280 test program) or a sample of the IDE (blink, climate_station)
TARGET    pico, uno; for the spike on the Uno: uno-spi, uno-i2c
COMPILER  llvm, or gcc for comparison
MODE      llvm only: small (link-time optimisation for size, default), lto, sect (one section per subprogram)

WORK (environment) is the folder set up by setup.sh. SKIP=signal,alloca,size leaves out repairs, to show what they are for.
"""
import concurrent.futures as cf
import glob, os, re, shutil, struct, subprocess as sp, sys, time, zlib

prog, target, cc = sys.argv[1:4]
mode = sys.argv[4] if len(sys.argv) > 4 else 'small' if cc == 'llvm' else 'gcc'
W, HERE = os.path.abspath(os.environ['WORK']), os.path.dirname(os.path.abspath(__file__))
SKIP = os.environ.get('SKIP', '').split(',')
A, LLVM, pico = W + '/ada-machine/ada-machine-spikes', W + '/tc/llvm/bin/', target == 'pico'
OUT = f'{W}/out/{prog}-{target}-{cc}-{mode}'
shutil.rmtree(OUT, ignore_errors=True); os.makedirs(OUT)
env = {**os.environ, 'GNAT_LLVM_PREFIX': W + '/tc/llvm', 'PATH': LLVM + ':' + os.environ['PATH']}

# ---- what differs per board ----
if pico:
    rts = os.path.dirname(glob.glob(W + '/alire/cache/builds/light_rp2040*/*/runtime_build.gpr')[0])
    rts_dirs, GNU, triple = [rts + '/gnat_user', rts + '/gnat'], W + '/tc/arm/bin/arm-eabi-', 'thumbv6m-none-eabi'
    cpu, gcc_cpu, asm_dir, asm = ['-mcpu=cortex-m0plus'], ['-mcpu=cortex-m0plus', '-mthumb'], rts + '/gnat', ['start-rom.S', 'boot2-w25qxx.S']
    app_flags, rts_flags = ['-Os'], ['-O2', '-gnatp', '-gnatn2']
    deps, board = ['rp2040_hal', 'rp2040_pac'], A + '/spike1_pico_board/config'
    spike = [A + '/' + d for d in ('spike1_pico/src', 'spike1_pico/test_on', 'test_support/common', 'test_support/halt_cortex_m')]
else:
    rts, bus = A + '/avrada_rts', target[4:] or 'spi'
    rts_dirs, GNU, triple = [rts + '/gnat', rts + '/config'], W + '/tc/avr/bin/avr-', 'avr'
    cpu, gcc_cpu, asm_dir, asm = ['-mcpu=atmega328p'], ['-mmcu=atmega328p'], rts + '/asm', ['ada_u32_img.S']
    app_flags, rts_flags = ['-Os', '-gnatp', f'-gnatec={rts}/gnat.adc'], ['-Os', '-gnatp', '-gnatVn', '-gnatn2', '-gnateDMCU=atmega328p', f'-gnatec={rts}/gnat.adc']
    deps, board = ['atmega328p_hal', 'atmega328p_pac'], A + '/spike2_avr/config'
    spike = [A + '/' + d for d in ('spike2_avr/src', 'spike2_avr/src/' + bus, 'spike2_avr/test_on', 'test_support/common', 'test_support/halt_avr')]

sample = f'{HERE}/../../data/projects/{prog}'
app = spike if prog == 'spike' else [sample + '/src', f'{sample}/boards/{target}']
crates = deps + ['machine', 'machine_blocking', 'machine_async', 'machine_regmap', 'bme280']
dirs = rts_dirs + app + [board] + [p for c in crates for p in (f'{A}/{c}/src', f'{A}/{c}/config') if os.path.isdir(p)]
include = ['-nostdinc'] + ['-I' + os.path.abspath(d) for d in dirs]
where = {}
for d in dirs:
    for f in os.listdir(d):
        if f.endswith(('.ads', '.adb')):
            where.setdefault(f, os.path.abspath(d))
rts_abs = {os.path.abspath(d) for d in rts_dirs}
ada = [LLVM + 'llvm-gcc', '--target=' + triple] + cpu if cc == 'llvm' else [GNU + 'gcc'] + gcc_cpu + ['-fno-delete-null-pointer-checks']
clang = [LLVM + 'clang', '--target=' + triple] + (cpu if pico else gcc_cpu)


def run(cmd):
    p = sp.run(cmd, cwd=OUT, env=env, capture_output=True, text=True)
    return p.returncode, (p.stdout + p.stderr).strip()


def must(cmd):
    rc, out = run(cmd)
    if rc:
        sys.exit(f'{" ".join(cmd)[:300]}\n{out[:3000]}')
    return out


def repair(ir, source):
    """What GNAT-LLVM 16.1.5 and LLVM 21.1.8 get wrong, put right in the intermediate code. See README.md."""
    done = []
    if not pico and 'signal' not in SKIP and re.search(r'Machine_Attribute\s*\(\w+,\s*"signal"\)', source):
        ir, n = re.subn(r'^define (dso_local )?void @__vector_', r'define \1avr_signalcc void @__vector_', ir, flags=re.M)
        done.append(f'{n} interrupt handlers')
    if not pico and 'alloca' not in SKIP:
        name = r'(%[-\w.$"]+)'
        ir, n = re.subn(rf'^  {name} = alloca i8, i16 {name}, align (\d+)$',
                        r'  \1.sz = add i16 \2, 1\n  \1.raw = alloca i8, i16 \1.sz, align \3\n  \1 = getelementptr inbounds i8, ptr \1.raw, i16 1', ir, flags=re.M)
        if len(re.findall(r'= alloca [^,]+, i16 %', ir)) != n:
            sys.exit('a dynamic array of a form that repair() does not know')
        if n:
            done.append(f'{n} dynamic arrays')
    if mode == 'small' and 'size' not in SKIP:
        groups = set(re.findall(r'^define .*?(#\d+)(?: [^{]*)?\{$', ir, re.M))
        ir = re.sub(r'^attributes (#\d+) = \{', lambda m: m[0] + (' minsize optsize' if m[1] in groups else ''), ir, flags=re.M)
    return ir, done


def compile_ada(path, flags, base):
    if cc == 'gcc':
        return run(ada + ['-c', '-ffunction-sections', '-fdata-sections'] + flags + include + [path, '-o', base + '.o'])
    rc, out = run(ada + ['-S', '-emit-llvm'] + flags + include + [path, '-o', base + '.s'])       # writes base.ll and base.ali
    if rc:
        return rc, out
    text = ''.join(open(p, errors='replace').read() for p in {path, path[:-1] + 's'} if os.path.exists(p))
    ir, done = repair(open(f'{OUT}/{base}.ll').read(), text)
    open(f'{OUT}/{base}.ll', 'w').write(ir)
    if done:
        print(f'  repaired {base}: ' + ', '.join(done))
    kind = ['-ffunction-sections', '-fdata-sections'] if mode == 'sect' else ['-emit-llvm']
    return run(clang + ['-c', '-Os', '-Wno-override-module', '-Wno-unused-command-line-argument'] + kind + [base + '.ll', '-o', base + '.o'])


def unit(f, rts_unit):
    flags = rts_flags + ['-gnatg', '-gnatyN', '-gnatws'] if rts_unit else app_flags + ['-gnatws']
    rc, out = compile_ada(f'{where[f]}/{f}', flags, f[:-4])
    ali = f'{OUT}/{f[:-4]}.ali'
    return f, rc, out, re.findall(r'^[WZ] \S+\s+(\S+\.ad[sb])\s', open(ali).read(), re.M) if os.path.exists(ali) else []


# ---- runtime library, then the program's closure ----
t0 = time.time()
lib = [f for f in sorted(where) if where[f] in rts_abs and (f.endswith('.adb') or f[:-1] + 'b' not in where)]
with cf.ThreadPoolExecutor(os.cpu_count()) as pool:
    results = list(pool.map(lambda f: unit(f, True), lib))
    bad = [(f, out) for f, rc, out, _ in results if rc and '(subunit)' not in out]
    print(f'runtime: {len(lib)} units, {time.time() - t0:.1f} s' + ''.join(f'\n  not compiled: {f}: {o.splitlines()[0]}' for f, o in bad))
    ar = [LLVM + 'llvm-ar'] if cc == 'llvm' else [GNU + 'ar']
    must(ar + ['rcs', 'libgnat.a'] + [f[:-4] + '.o' for f in lib if os.path.exists(f'{OUT}/{f[:-4]}.o')])
    t1 = time.time(); done = set(); todo = {'main.adb'}
    while todo:
        done |= todo; found = set()
        for f, rc, out, needs in pool.map(lambda f: unit(f, False), sorted(todo)):
            if rc:
                sys.exit(f'{f}\n{out[:3000]}')
            found |= {n[:-1] + 'b' if n[:-1] + 'b' in where else n for n in needs if n in where and where[n] not in rts_abs}
        todo = found - done
print(f'program: {len(done)} units, {time.time() - t1:.1f} s')

# ---- bind and link ----
t2 = time.time()
must([LLVM + 'llvm-gnatbind' if cc == 'llvm' else GNU + 'gnatbind', '-F', '-nostdlib', '-nostdinc', '-I' + OUT] + include[1:] + ['main.ali', '-o', 'b__main.adb'])
rc, out = compile_ada('b__main.adb', ['-gnatA', '-gnatws'] + app_flags[:2], 'b__main')
if rc:
    sys.exit(out)
objects = [f[:-4] + '.o' for f in sorted(done)] + ['b__main.o']
assembler = clang if cc == 'llvm' else [GNU + 'gcc'] + gcc_cpu
for a in asm:
    must(assembler + ['-c', f'{asm_dir}/{a}', '-o', a[:-2] + '.o'] + ['-I' + d for d in rts_dirs] + ([] if pico else ['-isystem', W + '/tc/avr/avr/include'])); objects.append(a[:-2] + '.o')


def gnu_file(name):
    p = sp.run([GNU + 'gcc', *gcc_cpu, '-print-libgcc-file-name' if name == 'libgcc.a' else '-print-file-name=' + name], capture_output=True, text=True).stdout.strip()
    if pico or cc == 'gcc':
        return p
    must([GNU + 'objcopy', '-g', p, name])                        # lld does not know some relocations in avr-gcc's debug sections
    return name


link = ['--gc-sections', '-Map=main.map']
if pico:
    link += [f'-L{rts}/ld/flash-2', f'-L{rts}/ld', f'-T{rts}/ld/common-ROM.ld']
    if cc == 'llvm':                                              # no exceptions are propagated: leave libgcc's unwinder out
        link += ['--defsym=__aeabi_unwind_cpp_pr0=0', '--defsym=__aeabi_unwind_cpp_pr1=0']
    start, libs = [], ['libgcc.a', 'libc.a']
else:
    script = open(W + '/tc/avr/avr/lib/ldscripts/avr5.x').read()
    if cc == 'llvm':                                              # GNU syntax and symbols in MEMORY that lld does not take
        script = re.sub(r'SORT\(\*\)\((\.[cd]tors)\)', r'*(SORT(\1))', script).replace('_etext = . ;', '. = ALIGN(16); _etext = . ;', 1)
        script = script.replace('ORIGIN = __TEXT_REGION_ORIGIN__, LENGTH = __TEXT_REGION_LENGTH__', 'ORIGIN = 0, LENGTH = 32K')
        script = script.replace('ORIGIN = __DATA_REGION_ORIGIN__, LENGTH = __DATA_REGION_LENGTH__', 'ORIGIN = 0x800100, LENGTH = 2K')
        open(OUT + '/sei.S', 'w').write('.section .text.sei,"ax",@progbits\n.global __builtin_avr_sei\n__builtin_avr_sei: sei\n ret\n')
        must(clang + ['-c', 'sei.S', '-o', 'sei.o']); objects.append('sei.o')      # a GCC built-in that LLVM does not have
    else:
        link += ['-mavr5', '-Tdata=0x800100', '--defsym=__TEXT_REGION_LENGTH__=32K']
    open(OUT + '/avr5.ld', 'w').write(script)
    link += ['-Tavr5.ld']; start, libs = [gnu_file('crtatmega328p.o')], ['libgcc.a', 'libc.a', 'libm.a', 'libatmega328p.a']
if mode in ('small', 'lto'):
    link += ['--lto-O2', '-plugin-opt=mcpu=' + ('cortex-m0plus' if pico else 'atmega328p')]
must([LLVM + 'ld.lld' if cc == 'llvm' else GNU + 'ld'] + link + start + objects + ['--start-group', 'libgnat.a'] + [gnu_file(l) for l in libs] + ['--end-group', '-o', 'main.elf'])
text, data, bss = map(int, must([GNU + 'size', 'main.elf']).splitlines()[1].split()[:3])
print(f'bind and link: {time.time() - t2:.1f} s\nflash {text + data} bytes, RAM {data + bss} bytes\n{OUT}/main.elf')

# ---- the file a person can flash ----
if pico:
    must([GNU + 'objcopy', '-O', 'binary', 'main.elf', 'main.bin']); image = open(OUT + '/main.bin', 'rb').read()
    crc = 0xFFFFFFFF                                              # the boot ROM runs boot2 only if this matches
    for byte in image[:252]:
        crc ^= byte << 24
        for _ in range(8):
            crc = (crc << 1 ^ (0x04C11DB7 if crc & 0x80000000 else 0)) & 0xFFFFFFFF
    if crc != struct.unpack('<I', image[252:256])[0]:
        sys.exit('boot2 checksum is wrong: the Pico would not start this image')
    pages = [image[i:i + 256].ljust(256, b'\0') for i in range(0, len(image), 256)]
    with open(OUT + '/main.uf2', 'wb') as f:
        for i, p in enumerate(pages):
            f.write(struct.pack('<8I', 0x0A324655, 0x9E5D5157, 0x2000, 0x10000000 + 256 * i, 256, i, len(pages), 0xE48BFF56) + p.ljust(476, b'\0') + struct.pack('<I', 0x0AB16F30))
else:
    must([GNU + 'objcopy', '-O', 'ihex', '-j', '.text', '-j', '.data', 'main.elf', 'main.hex'])
