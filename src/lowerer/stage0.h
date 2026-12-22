/* The stage 0 files, in the order they load: the kernel, then the port and the lowerer, sealed with
   it, then the extensions, which stay open. tools/shen0/compiler/runtime-input.shen reads this list
   for the Shen/0 runtime, and so do legacy/runtime/main.c and legacy/tests/test_kl.c. */
#ifndef SJ_STAGE0_H
#define SJ_STAGE0_H

static const char *const stage0_files[] = {
    "toplevel", "core", "sys", "dict", "sequent", "yacc", "reader", "prolog", "track", "load",
    "writer", "macros", "declarations", "types", "t-star", "init", "shen-jit", "lower",
    "extension-features", "extension-launcher", "extension-programmable-pattern-matching",
    "extension-namespaces", "extension-expand-dynamic", "extension-type-annotations",
    "extension-source-positions"};
enum { STAGE0_FILES = sizeof stage0_files / sizeof stage0_files[0], SEALED_FILES = 18 };

#endif
