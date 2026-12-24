/* A C host gets the same value API as a Shen foreign procedure, for the life of the VM. */
#define _GNU_SOURCE /* dladdr on Linux */
#include "../../include/shen-jit.h"
#include "jit.h"
#include "startup.h"

#include <dlfcn.h>

shen_vm *shen_jit_open(const char *image_path)
{
    /* Search for modules and adapters relative to this library, even when the host
       and the image are in other directories. dladdr's name lives until dlclose. */
    Dl_info info;
    static const char here;
    if (!image_path || !dladdr(&here, &info) || !info.dli_fname)
        return NULL;
    VM *vm = sj_start(image_path, info.dli_fname);
    return vm ? &vm->api : NULL;
}

void shen_jit_enable_interrupts(shen_vm *sv)
{
    if (!sv)
        return;
    VM *vm = vm_of(sv);
    if (vm->nhandlers || vm_host_interrupts(vm))
        return;
    jit_catch_interrupts(vm);
    __atomic_store_n(&vm->host_interrupts, true, __ATOMIC_RELAXED);
}

/* Both exported requests call a private helper so resolving either one is
   sufficient even when the host uses lazy symbol binding. */
static void request_interrupt(shen_vm *sv, uint32_t id)
{
    if (sv && id && vm_host_interrupts(vm_of(sv)))
        vm_request_interrupt(vm_of(sv), id);
}

void shen_jit_raise_interrupt(shen_vm *sv, uint32_t id) { request_interrupt(sv, id); }

void shen_jit_raise_keyboard_interrupt(shen_vm *sv) { request_interrupt(sv, 1); }

uint32_t shen_jit_interrupt_id(shen_vm *sv)
{
    return sv ? exception_interrupt_id(vm_of(sv)->exception) : 0;
}

void shen_jit_close(shen_vm *sv)
{
    if (!sv)
        return;
    VM *vm = vm_of(sv);
    vm_close_files(vm);
    jit_destroy(vm);
    vm_destroy(vm);
}

static V call_by_name(VM *vm, const char *name, size_t n, const V *args)
{
    vm->exception = vm->trace = V_NIL;
    if (!name || (n && !args) || n > vm->stack_max_words)
        return sj_raise(vm, "invalid arguments to shen_jit_call");

    for (size_t i = 0; i < n; i++)
        if (args[i] == SHEN_NONE || args[i] == SHEN_ERROR)
            return sj_raise(vm, "invalid Shen argument");

    shen_value f = shen_function(&vm->api, name);
    if (f == SHEN_NONE) {
        char message[256];
        snprintf(message, sizeof message, "undefined Shen function: %s", name);
        return sj_raise_text(vm, message);
    }
    return ffi_call(vm, f, n, args);
}

shen_value shen_jit_call(shen_vm *sv, const char *name, size_t n, const shen_value *args)
{
    if (!sv)
        return SHEN_ERROR;
    VM *vm = vm_of(sv);
    vm_begin_host_call(vm);
    return call_by_name(vm, name, n, args);
}

shen_value shen_jit_eval(shen_vm *sv, const char *source)
{
    if (!sv)
        return SHEN_ERROR;
    VM *vm = vm_of(sv);
    vm_begin_host_call(vm);
    if (!source)
        return shen_raise(sv, "missing Shen source");
    shen_value text = shen_make_string(sv, source, strlen(source));
    if (text == SHEN_ERROR)
        return SHEN_ERROR;
    return call_by_name(vm, "shen.x.launcher.eval-string", 1, &text);
}
