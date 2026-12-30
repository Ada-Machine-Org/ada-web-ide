#!/usr/bin/env python3
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Compile GNAT-LLVM's front end and binder to WebAssembly with the released GNAT-LLVM, and link them with LLVM and lld.

Environment: WC, the folder setup.sh works in; WORK with the released compiler. Result: $WC/dist/gnat1.wasm.gz and gnatbind.wasm.gz.
"""
import concurrent.futures as cf, glob, gzip, os, re, subprocess as sp, sys, time
W, HERE = os.environ['WC'], os.path.dirname(os.path.abspath(__file__))
TC = os.environ.get('LLVM_GNAT', os.environ['WORK'] + '/tc/llvm'); L = W + '/gnl/llvm-interface'
RTS, SDK, OUT, DIST = TC + '/lib/gnat-llvm/wasm32/rts-wasm-wasi-eh', W + '/sdk', L + '/ow', W + '/dist'
env = {**os.environ, 'GNAT_LLVM_PREFIX': TC, 'PATH': TC + '/bin:' + os.environ['PATH']}
target = ['--target=wasm32-wasip1', '--sysroot=' + SDK + '/share/wasi-sysroot']
os.makedirs(OUT, exist_ok=True); os.makedirs(DIST, exist_ok=True)


def must(cmd, cwd=OUT):
    p = sp.run(cmd, cwd=cwd, env=env, capture_output=True, text=True)
    if p.returncode:
        sys.exit(f'{cmd[0]} ... {" ".join(cmd[-3:])[:400]}\n{(p.stdout + p.stderr)[:4000]}')
    return p.stdout + p.stderr


# The WASI runtime has most of the library units GNAT uses; the others come from GNAT's own sources (rtx).
in_rts = set(os.listdir(RTS + '/adainclude')); compiled = {f for f in in_rts if os.path.exists(f'{RTS}/adalib/{f[:-4]}.ali')}
os.makedirs(L + '/rtx', exist_ok=True)
for p in glob.glob(L + '/gnat_src/libgnat/*.ad[sb]'):
    f = os.path.basename(p)
    if '__' not in f and f not in in_rts and not os.path.exists(f'{L}/obj/{f}') and not os.path.lexists(f'{L}/rtx/{f}'):
        os.symlink(p, f'{L}/rtx/{f}')
dirs = [L, L + '/obj', L + '/gnat_src', L + '/ccg', W + '/llvm-bindings/adainclude', L + '/rtx']; where = {}
for d in dirs:
    for f in os.listdir(d):
        if f.endswith(('.ads', '.adb')) and os.path.exists(f'{d}/{f}'):
            where.setdefault(f, d)
gnat = ['llvm-gcc', '--target=wasm32-wasip1', '--RTS=' + RTS, '-c'] + ['-I' + d for d in dirs]


def unit(f):
    base = f'{OUT}/{f[:-4]}'
    if not (os.path.exists(base + '.o') and os.path.getmtime(base + '.o') > os.path.getmtime(f'{where[f]}/{f}')):
        inline = '-gnatp' if f.startswith('ccg') else '-gnatpn'     # with n the released compiler takes the name CCG in Options for the package; we never generate C
        must(gnat + ['-O1', '-gnatg', '-gnatws', inline, f'-gnatep={L}/prep.control', '-gnateDLLVM_Version_Major=21', f'-gnatec={L}/gnat.adc', f'{where[f]}/{f}', '-o', base + '.o'])
    return re.findall(r'^[WZ] \S+\s+(\S+\.ad[sb])\s', open(base + '.ali').read(), re.M)


def program(main, pool):
    done, todo = set(), {main + '.adb'}
    while todo:
        done |= todo; found = set()
        for used in pool.map(unit, sorted(todo)):
            for s in used:
                b = s[:-1] + 'b'; home = where.get(s, where.get(b))
                if home and not ((s in compiled or b in compiled) and home != L + '/obj'):
                    found.add(b if b in where else s)
        todo = found - done
    d = f'{OUT}/b_{main}'; os.makedirs(d, exist_ok=True)
    must(['llvm-gnatbind', '--RTS=' + RTS, f'-I{OUT}', f'-I{L}/obj', f'-aI{L}/gnat_src', f'{OUT}/{main}.ali', '-o', f'b__{main}.adb'], d)
    must(gnat + ['-gnatA', '-gnatws', f'-I{OUT}', f'b__{main}.adb', '-o', f'{OUT}/b__{main}.o'], d)
    print(f'{main}: {len(done)} units')
    return [f'b__{main}.o'] + [f[:-4] + '.o' for f in sorted(done)]


t0 = time.time()
with cf.ThreadPoolExecutor(os.cpu_count()) as pool:
    gnat1, gnatbind = program('gnat1drv', pool), program('gnatbind', pool)
for f, src, extra in (('gcc_missing', L + '/gcc_missing.c', []), ('targext', L + '/targext.c', []), ('link', L + '/gnat_src/link.c', ['-Dlinux'])):
    must([SDK + '/bin/clang', *target, '-O2', '-DGNAT_VERSION_STRING="16.1.0"', *extra, '-c', src, '-o', f'c_{f}.o'])
cxx = [SDK + '/bin/clang++', *target, '-std=c++17', '-fno-exceptions', '-fno-rtti', '-Oz', '-D_WASI_EMULATED_MMAN', '-mcpu=lime1', '-w',
       *(f'-I{W}/{d}' for d in ('llvm/llvm/include', 'lw/include', 'llvm/clang/include', 'lw/tools/clang/include', 'llvm/lld/include')), f'-I{L}', f'-I{L}/obj']
for f, src in (('llvm_wrapper', L + '/llvm_wrapper.cc'), ('llvm_wrapper2', L + '/llvm_wrapper2.cc'), ('main', HERE + '/src/main.cc')):
    must(cxx + ['-c', src, '-o', f'c_{f}.o'])

glue = ['c_link.o', 'c_targext.o', 'c_gcc_missing.o']; lib = [RTS + '/adalib/libgnat.a']
wasi = ['-lwasi-emulated-signal', '-lwasi-emulated-getpid', '-lwasi-emulated-process-clocks', '-lwasi-emulated-mman', '-Wl,--stack-first,--gc-sections,--strip-debug,-z,stack-size=8388608,--max-memory=4294967296']
llvm = [*glob.glob(W + '/lw/lib/libLLVM*.a'), *(f'{W}/lw/lib/lib{x}.a' for x in ('lldELF', 'lldCommon', 'clangBasic'))]
for name, objects in (('gnatbind', gnatbind + glue + lib), ('gnat1', ['c_main.o'] + gnat1 + glue + ['c_llvm_wrapper.o', 'c_llvm_wrapper2.o'] + lib + llvm)):
    must([SDK + '/bin/clang++', *target, '-o', f'{OUT}/{name}.wasm', *objects, *wasi])
    must([W + '/binaryen/bin/wasm-opt', '-Oz', '--all-features', '--disable-gc', '--disable-custom-descriptors', f'{OUT}/{name}.wasm', '-o', f'{DIST}/{name}.wasm'])
    data = open(f'{DIST}/{name}.wasm', 'rb').read(); gz = gzip.compress(data, 9, mtime=0); open(f'{DIST}/{name}.wasm.gz', 'wb').write(gz)
    print(f'{name}.wasm: {os.path.getsize(f"{OUT}/{name}.wasm") / 1e6:.1f} MB linked, {len(data) / 1e6:.1f} MB optimised, {len(gz) / 1e6:.1f} MB compressed')
print(f'{time.time() - t0:.0f} s')
