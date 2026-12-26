#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compile Libadalang and a driver to WebAssembly with the released GNAT-LLVM.

Usage: build.py lal [-j N]     Environment: LAL, the folder setup.sh works in; LLVM_GNAT, WASI_SDK, WASM_OPT as in tools/build-ada.sh; GNAT_SRC, GCC's libgnat folder as patched by ../browser-compiler/setup.sh.
Result: $LAL/<main>.wasm (optimised). LEVEL sets the optimisation of the generated units, for example LEVEL=-O1.
"""
import concurrent.futures as cf, glob, gzip, os, re, resource, subprocess as sp, sys, threading, time
HERE, LAL = os.path.dirname(os.path.abspath(__file__)), os.environ['LAL']
TC, SDK, OPT = (os.environ[x] for x in ('LLVM_GNAT', 'WASI_SDK', 'WASM_OPT'))
MAIN = sys.argv[1]; JOBS = int(sys.argv[sys.argv.index('-j') + 1]) if '-j' in sys.argv else 2
LEVEL = os.environ.get('LEVEL', '-O1'); BUILD = f'{LAL}/obj{LEVEL}'; SRC = f'{LAL}/flat'; GEN = os.environ.get('LAL_SOURCE', LAL + '/src/libadalang')
RTS = TC + '/lib/gnat-llvm/wasm32/rts-wasm-wasi-eh'
env = {**os.environ, 'GNAT_LLVM_PREFIX': TC, 'PATH': TC + '/bin:' + os.environ['PATH']}
for d in (BUILD, SRC): os.makedirs(d, exist_ok=True)

sp.run([sys.executable, HERE + '/prepare.py'], check=True)
# One flat folder with every source under the name GNAT expects. Later folders win: the stubs replace what a browser has no use for.
s = LAL + '/src'
folders = [f'{s}/gnatcoll-core/minimal/src', f'{s}/gnatcoll-core/core/src', f'{s}/gnatcoll-core/core/src/os', f'{s}/gnatcoll-core/core/src/os/unix', f'{s}/gnatcoll-core/core/src/hash', f'{s}/gnatcoll-core/core/src/hash/xxhash',
           f'{s}/gnatcoll-core/core/src/hash/blake3', f'{s}/gnatcoll-core/core/src/paragraph_filling', f'{s}/gnatcoll-bindings/gmp', f'{s}/gnatcoll-bindings/iconv', f'{s}/adasat/src', f'{s}/langkit/langkit/support',
           f'{GEN}/src', f'{LAL}/patched', f'{HERE}/stubs', f'{HERE}/driver', f'{HERE}/../../ada/common']
for f in os.listdir(SRC): os.remove(f'{SRC}/{f}')
where = {}
for d in folders:
    for p in glob.glob(d + '/*.ad[sb]'):
        n = os.path.basename(p)
        if re.search('__(win32|windows|osx|x8664)', n) or n == 'gnatcoll-os-fs-open_pipe__unix.adb': continue
        where[re.sub('__(unix|linux|generic)', '', n)] = os.path.realpath(p)
    if d.endswith('/stubs'):                       # a stub without a body has none
        for p in glob.glob(d + '/*.ads'):
            if not os.path.exists(p[:-1] + 'b'): where.pop(os.path.basename(p)[:-1] + 'b', None)
# library units that the released runtime lacks, from GNAT's own sources
lib = os.environ['GNAT_SRC']; have = set(os.listdir(RTS + '/adainclude')); rtx = set()
for n in os.listdir(lib):
    if n.endswith(('.ads', '.adb')) and '__' not in n and n not in have:
        rtx.add(n)
        if n not in where: where[n] = f'{lib}/{n}'
for n, p in where.items(): os.symlink(p, f'{SRC}/{n}')

gnat = ['llvm-gcc', '--target=wasm32-wasip1', '--RTS=' + RTS, '-c', '-I' + SRC]
compiled = {os.path.basename(p)[:-4] for p in glob.glob(RTS + '/adalib/*.ali')}
figures = []


def must(cmd, cwd=BUILD):
    p = sp.Popen(cmd, cwd=cwd, env=env, stdout=sp.PIPE, stderr=sp.STDOUT, text=True)
    out = p.stdout.read(); _, status, use = os.wait4(p.pid, 0)
    if status: raise SystemExit(f'{" ".join(cmd)[:600]}\nstatus {status}, {use.ru_maxrss // 1024} MB\n{out[:6000]}')
    return out, use


def fresh(f, base):                                # is the object newer than every source it was made from?
    if not (os.path.exists(base + '.o') and os.path.exists(base + '.ali')): return False
    made = os.path.getmtime(base + '.o')
    return all(os.path.getmtime(where[n]) < made for n in {f, *re.findall(r'^D (\S+)', open(base + '.ali').read(), re.M)} if n in where)


def unit(f):
    base = f'{BUILD}/{f[:-4]}'
    if not fresh(f, base):
        t = time.time(); level = LEVEL if re.match('libadalang-(impl|parsers_impl|analysis|generic_intro|lexer_state)', f) else '-O2'
        if os.path.exists(base + '.o'): os.remove(base + '.o')
        extra = ['-gnatg'] if f in rtx else ['-gnat2022'] if re.match('lal_|json|bridge', f) else ['-gnatX']
        _, use = must(gnat + [level, *extra, '-gnatws', f'{SRC}/{f}', '-o', base + '.o'])
        figures.append((time.time() - t, use.ru_maxrss // 1024, os.path.getsize(base + '.o') // 1024, f))
        if time.time() - t > 20: print('%6.0f s %6d MB memory %7d KB object  %s' % figures[-1], flush=True)
    return re.findall(r'^[WZ] \S+\s+(\S+\.ad[sb])\s', open(base + '.ali').read(), re.M)


t0 = time.time(); done, todo, failed = set(), {MAIN + '.adb'}, []
with cf.ThreadPoolExecutor(JOBS) as pool:
    def safe(f):
        try: return unit(f)
        except SystemExit as e: failed.append((f, str(e))); return []
    while todo:
        done |= todo; found = set()
        for used in pool.map(safe, sorted(todo)):
            for n in used:
                b = n[:-1] + 'b'
                if n in where or b in where: found.add(b if b in where else n)
        todo = found - done
for f, e in failed: print('FAILED', f, e, sep='\n')
print(f'{len(done)} units, {time.time() - t0:.0f} s, {len(failed)} failed', flush=True)
if failed: sys.exit(1)

# ---- C: what is left of GMP and iconv ----
clang = [SDK + '/bin/clang', '--target=wasm32-wasip1', '--sysroot=' + SDK + '/share/wasi-sysroot']
c = [f'{HERE}/stubs/support.c', f'{s}/gnatcoll-core/minimal/src/gnatcoll_atomics.c', *sorted(glob.glob(f'{GEN}/src/builtin_files/*.c'))]
NAMES = os.environ.get('NAMES')           # keep names and report exceptions, to look for a fault
for p in c: must(clang + ['-O2', *(['-DNAMES'] if NAMES else []), f'-I{s}/gmp/mini-gmp', '-c', p, '-o', f'c_{os.path.basename(p)[:-2]}.o'])
b = f'{BUILD}/bind_{MAIN}'; os.makedirs(b, exist_ok=True)
must(['llvm-gnatbind', *(['-n'] if MAIN == 'lal' else []), '--RTS=' + RTS, f'-aO{BUILD}', f'-aI{SRC}', f'{BUILD}/{MAIN}.ali', '-o', f'b__{MAIN}.adb'], b)
must(gnat + ['-gnatA', '-gnatws', f'b__{MAIN}.adb', '-o', f'b__{MAIN}.o'], b)
reactor = ['-mexec-model=reactor', *(f'-Wl,--export={e}' for e in ('room', 'call', 'value_at', 'value_length', 'data_at', 'data_length', 'adainit'))] if MAIN == 'lal' else []
print(must(clang + reactor + ['-o', f'{BUILD}/{MAIN}.wasm', f'{b}/b__{MAIN}.o', *(f'{f[:-4]}.o' for f in sorted(done)), *(f'c_{os.path.basename(p)[:-2]}.o' for p in c), RTS + '/adalib/libgnat.a',
      '-lwasi-emulated-signal', '-lwasi-emulated-getpid', '-lwasi-emulated-process-clocks', '-lwasi-emulated-mman', *(['-Wl,--wrap=__gnat_debug_raise_exception'] if NAMES else []), '-Wl,--gc-sections,--strip-debug,--stack-first,-z,stack-size=8388608,--max-memory=4294967296'])[0], end='')
if NAMES: sys.exit(f'{BUILD}/{MAIN}.wasm')
must([OPT, os.environ.get('SIZE', '-Oz'), '--all-features', '--disable-gc', '--disable-custom-descriptors', f'{BUILD}/{MAIN}.wasm', '-o', f'{LAL}/{MAIN}.wasm'])
data = open(f'{LAL}/{MAIN}.wasm', 'rb').read()
print(f'{MAIN}.wasm: {os.path.getsize(f"{BUILD}/{MAIN}.wasm") / 1e6:.1f} MB linked, {len(data) / 1e6:.1f} MB optimised, {len(gzip.compress(data, 9, mtime=0)) / 1e6:.1f} MB compressed, {time.time() - t0:.0f} s')
