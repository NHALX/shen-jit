/* Test-only count of the heap words allocated between two calls, inline JIT allocation included.
   It assumes what include/shen.h does not promise, and both runtimes do: small objects are allocated
   one after another, and a collection moves them. An object of 256 KB or more, which has a block of
   its own, is not counted. */
#include "../include/shen.h"
#include <stdint.h>
#include <stdio.h>

static shen_root_box *mark;
static uintptr_t marked;

/* The address of a new buffer's bytes. */
static uintptr_t allocate(shen_vm *vm, shen_value *buffer)
{
    *buffer = shen_make_bytes(vm, NULL, 8);
    return *buffer == SHEN_ERROR ? 0 : (uintptr_t)shen_bytes_data(vm, *buffer, NULL);
}

shen_value shen_test_tun_mark(shen_vm *vm, shen_value *args)
{
    (void)args;
    shen_value buffer;
    if (mark)
        shen_root_delete(mark);
    mark = NULL;
    marked = allocate(vm, &buffer);
    if (!marked)
        return SHEN_ERROR;
    mark = shen_root_new(vm, buffer);
    return mark ? shen_make_fixnum(0) : shen_raise(vm, "heap probe: out of memory");
}

/* The words since the mark, or -1 if a collection has moved it. */
shen_value shen_test_tun_words(shen_vm *vm, shen_value *args)
{
    (void)args;
    enum { BUFFER = 16 }; /* a header and 8 bytes */
    shen_value buffer;
    if (!mark)
        return shen_raise(vm, "heap probe: missing mark");
    uintptr_t now = allocate(vm, &buffer);
    uintptr_t start = now ? (uintptr_t)shen_bytes_data(vm, shen_root_get(mark), NULL) : 0;
    shen_root_delete(mark);
    mark = NULL;
    if (!now)
        return SHEN_ERROR;
    if (start != marked)
        return shen_make_fixnum(-1);
    return shen_make_fixnum((int64_t)(now - marked - BUFFER) / 8);
}

shen_value shen_test_tun_notify(shen_vm *vm, shen_value *args)
{
    (void)vm;
    int64_t event = shen_fixnum(args[0]);
    puts(event == 0 ? "TUN ready" : event == 1 ? "UDP queue full" : "IPv6 ready");
    fflush(stdout);
    return SHEN_TRUE;
}
