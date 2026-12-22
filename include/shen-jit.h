/* Hosting Shen/JIT from C. Link to libshen-jit or load these functions with dlsym.
   The value, root and exception functions in shen.h use the table in *vm. */
#ifndef SHEN_JIT_H
#define SHEN_JIT_H

#include "shen.h"

#ifdef __cplusplus
extern "C" {
#endif

/* Load a trusted, separate image from the same build, e.g. "build/shen-jit.img".
   NULL on failure. Use each VM on its opening thread except for the two
   signal-safe interrupt requests below.
   Check (*vm)->version against SHEN_API_VERSION before using the table. */
SHEN_EXPORT shen_vm *shen_jit_open(const char *image_path);

/* Call the current definition by name with n Shen values (args may be NULL for n == 0),
   or evaluate one or more forms and return the last value. Both may collect. On SHEN_ERROR,
   read shen_exception_message(vm) before calling again. */
SHEN_EXPORT shen_value shen_jit_call(shen_vm *vm, const char *name, size_t n, const shen_value *args);
SHEN_EXPORT shen_value shen_jit_eval(shen_vm *vm, const char *source);

/* Interrupt checks are off by default. Enable once on the opening thread while
   idle, ideally just after open. May collect and invalidate compiled code, so
   root live values first. Repeated calls, NULL and calls from a guest callback
   have no effect. Leaves signal handlers alone. Never call from a signal handler. */
SHEN_EXPORT void shen_jit_enable_interrupts(shen_vm *vm);

/* The two signal-safe entry points. Request an interrupt of the active call
   on an enabled VM. ID 1 is the keyboard interrupt, 0 is ignored. First pending
   ID wins. NULL, idle and disabled VMs ignore requests. A blocking foreign call
   can delay delivery. Resolve the entry point before installing the handler
   and ensure no handler can use the VM after it closes. */
SHEN_EXPORT void shen_jit_raise_interrupt(shen_vm *vm, uint32_t id);
SHEN_EXPORT void shen_jit_raise_keyboard_interrupt(shen_vm *vm);

/* On SHEN_ERROR, read before calling again. Returns 0 for an ordinary error. */
SHEN_EXPORT uint32_t shen_jit_interrupt_id(shen_vm *vm);

/* A host roots live values across allocating calls with shen_root and explicitly
   unroots them before their C locals go out of scope. Delete root boxes before close.
   Close invalidates the VM and its values. Close all VMs before dlclose. NULL is OK. */
SHEN_EXPORT void shen_jit_close(shen_vm *vm);

#ifdef __cplusplus
}
#endif
#endif
