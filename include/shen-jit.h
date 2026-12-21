/* Hosting Shen/JIT from C. Link to libshen-jit or load these four functions with dlsym.
   The value, root and exception functions in shen.h use the table in *vm. */
#ifndef SHEN_JIT_H
#define SHEN_JIT_H

#include "shen.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Load a trusted, separate image from the same build, e.g. "build/shen-jit.img".
   NULL on failure. Each VM is independent. Use it only on the thread that opened it.
   Check (*vm)->version against SHEN_API_VERSION before using the table. */
SHEN_EXPORT shen_vm *shen_jit_open(const char *image_path);

/* Call the current definition by name with n Shen values (args may be NULL for n == 0),
   or evaluate one or more forms and return the last value. Both may collect. On SHEN_ERROR,
   read shen_exception_message(vm) before calling again. */
SHEN_EXPORT shen_value shen_jit_call(shen_vm *vm, const char *name, size_t n, const shen_value *args);
SHEN_EXPORT shen_value shen_jit_eval(shen_vm *vm, const char *source);

/* A host roots live values across allocating calls with shen_root and explicitly
   unroots them before their C locals go out of scope. Delete root boxes before close.
   Close invalidates the VM and its values. Close all VMs before dlclose. NULL is OK. */
SHEN_EXPORT void shen_jit_close(shen_vm *vm);

#ifdef __cplusplus
}
#endif
#endif
