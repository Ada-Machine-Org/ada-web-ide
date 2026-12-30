// SPDX-License-Identifier: AGPL-3.0-or-later
// One WebAssembly program for GNAT-LLVM's gnat1 and for ld.lld, so that both share a single copy of LLVM.
// The name it is called by decides, as with busybox.
#include "lld/Common/Driver.h"
#include "llvm/Support/raw_ostream.h"
#include <cstdio>
#include <cstring>

LLD_HAS_DRIVER(elf)

extern "C" {
int gnat_argc = 0;
const char **gnat_argv = nullptr;
const char **gnat_envp = nullptr;
extern char **environ;
int ada_main(int, char **, char **) __asm__("main"); // from the Ada binder

// What argv.c of the runtime has; that file also defines the entry point, which is ours here.
int __gnat_arg_count(void) { return gnat_argc; }
int __gnat_len_arg(int i) { return gnat_argv ? strlen(gnat_argv[i]) : 0; }
void __gnat_fill_arg(char *a, int i) { if (gnat_argv) memcpy(a, gnat_argv[i], strlen(gnat_argv[i])); }
int __gnat_env_count(void) { int i = 0; while (gnat_envp[i]) i++; return i; }
int __gnat_len_env(int i) { return gnat_envp ? strlen(gnat_envp[i]) : 0; }
void __gnat_fill_env(char *a, int i) { if (gnat_envp) memcpy(a, gnat_envp[i], strlen(gnat_envp[i])); }

// LLVM can load plug-ins; WASI cannot.
void *dlopen(const char *, int) { return nullptr; }
void *dlsym(void *, const char *) { return nullptr; }
int dlclose(void *) { return -1; }
char *dlerror(void) { static char s[] = "plug-ins are not supported"; return s; }

// For -fcallgraph-info, which the IDE does not use; GNAT-LLVM reports it if this fails.
FILE *tmpfile(void) { return nullptr; }

int __main_argc_argv(int argc, char **argv) {
  if (argc && strstr(argv[0], "ld.lld")) {
    llvm::SmallVector<const char *, 64> args(argv, argv + argc);
    bool ok = lld::elf::link(args, llvm::outs(), llvm::errs(), /*exitEarly=*/true, /*disableOutput=*/false);
    llvm::outs().flush();
    return ok ? 0 : 1;
  }
  return ada_main(argc, argv, environ);
}
}
