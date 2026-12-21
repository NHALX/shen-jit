/* Interrupt a running Shen function from a single-threaded POSIX host.
   Build from the checkout with
   cc -std=c11 -Iinclude example-apps/ctrl-c.c -Lbuild -lshen-jit -Wl,-rpath,"$PWD/build" -o build/ctrl-c
   build/ctrl-c build/shen-jit.img
*/
#define _POSIX_C_SOURCE 200809L
#include "shen-jit.h"
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>

_Static_assert(ATOMIC_POINTER_LOCK_FREE == 2, "the handler needs lock-free pointers");
static _Atomic(shen_vm *) active;

static void on_sigint(int sig)
{
    (void)sig;
    shen_jit_interrupt(atomic_load_explicit(&active, memory_order_relaxed));
}

int main(int argc, char **argv)
{
    if (argc != 2) {
        fprintf(stderr, "Usage: %s IMAGE\n", argv[0]);
        return 1;
    }
    shen_vm *vm = shen_jit_open(argv[1]);
    if (!vm || (*vm)->version != SHEN_API_VERSION) {
        fprintf(stderr, "Cannot open image with this library and API.\n");
        shen_jit_close(vm);
        return 1;
    }
    shen_jit_enable_interrupts(vm); /* On the VM thread, before compiling any Shen code. */
    int rc = 1;
    if (shen_jit_eval(vm, "(define spin N -> (spin (+ N 1)))") == SHEN_ERROR) {
        fprintf(stderr, "Cannot define spin.\n");
        goto done;
    }

    shen_jit_interrupt(NULL); /* Resolve any lazy binding before installing the handler. */
    struct sigaction action = {0}, previous;
    sigemptyset(&action.sa_mask);
    action.sa_handler = on_sigint;
    if (sigaction(SIGINT, &action, &previous) != 0) {
        perror("sigaction");
        goto done;
    }
    atomic_store(&active, vm);
    puts("Running. Press Ctrl-C to stop the Shen loop.");
    fflush(stdout);
    shen_value zero = shen_make_fixnum(0);
    shen_value result = shen_jit_call(vm, "spin", 1, &zero);
    atomic_store(&active, NULL);
    if (sigaction(SIGINT, &previous, NULL) != 0) {
        perror("restore SIGINT");
        goto done;
    }

    char message[128];
    shen_value error = shen_exception_message(vm);
    if (result != SHEN_ERROR || error == SHEN_NONE || error == SHEN_ERROR ||
        shen_string_copy(vm, error, message, sizeof message) < 0 || strcmp(message, "interrupted")) {
        fprintf(stderr, "Expected an interruption error.\n");
        goto done;
    }
    printf("Shen returned SHEN_ERROR with message \"%s\".\n", message);
    if (shen_jit_eval(vm, "(+ 40 2)") != shen_make_fixnum(42)) {
        fprintf(stderr, "VM reuse check failed.\n");
        goto done;
    }
    puts("The same VM returned 42.");
    rc = 0;
done:
    shen_jit_close(vm);
    return rc;
}
