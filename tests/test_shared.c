/* A host that links only to the system loader. */
#include "shen-jit.h"
#include <dlfcn.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>

#define CHECK(cond) do {                                                    \
    if (!(cond)) {                                                          \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #cond); \
        return 1;                                                           \
    }                                                                       \
} while (0)

int main(int argc, char **argv)
{
    CHECK(argc == 4);
    void (*old_handler)(int) = signal(SIGINT, SIG_IGN);
    CHECK(old_handler != SIG_ERR);
    void *lib = dlopen(argv[1], RTLD_NOW | RTLD_LOCAL);
    if (!lib) {
        fprintf(stderr, "%s\n", dlerror());
        return 1;
    }
    shen_vm *(*open_session)(const char *) = dlsym(lib, "shen_jit_open");
    shen_value (*eval)(shen_vm *, const char *) = dlsym(lib, "shen_jit_eval");
    shen_value (*call)(shen_vm *, const char *, size_t, const shen_value *) = dlsym(lib, "shen_jit_call");
    void (*close_session)(shen_vm *) = dlsym(lib, "shen_jit_close");
    void (*enable_interrupts)(shen_vm *) = dlsym(lib, "shen_jit_enable_interrupts");
    void (*keyboard)(shen_vm *) = dlsym(lib, "shen_jit_raise_keyboard_interrupt");
    void (*raise_interrupt)(shen_vm *, uint32_t) = dlsym(lib, "shen_jit_raise_interrupt");
    uint32_t (*interrupt_id)(shen_vm *) = dlsym(lib, "shen_jit_interrupt_id");
    CHECK(open_session && eval && call && close_session && enable_interrupts);
    CHECK(keyboard && raise_interrupt && interrupt_id && interrupt_id(NULL) == 0);
    enable_interrupts(NULL);
    keyboard(NULL);
    raise_interrupt(NULL, 7);

    CHECK(!open_session("no-such-shen-jit-image.img"));
    CHECK(!open_session(argv[1])); /* The library itself carries no image. */
    shen_vm *a = open_session(argv[2]);
    shen_vm *b = open_session(argv[3]);
    CHECK(a && b && (*a)->version == SHEN_API_VERSION && (*b)->version == SHEN_API_VERSION);
    enable_interrupts(b); /* Fresh VM, before compiling anything. */
    /* The second image already holds compiled definitions. Call one before any eval. */
    shen_value input = shen_make_fixnum(7);
    CHECK(call(b, "from-image", 1, &input) == shen_make_fixnum(42));
    CHECK(call(a, "from-image", 1, &input) == SHEN_ERROR);
    shen_value vector = shen_make_vector(a, 5, input);
    CHECK(vector != SHEN_ERROR && shen_vector_length(a, vector) == 5);
    CHECK(call(a, "shen-jit.absvector-length", 1, &vector) == shen_make_fixnum(5));
    CHECK(eval(a, "(define wrap X S -> [(* X 2) S]) (head (wrap 3 ok))") == shen_make_fixnum(6));
    CHECK(eval(b, "(define wrap X S -> X) (wrap 3 ok)") == shen_make_fixnum(3));
    /* A fixed closure crosses the same ABI as a named procedure. */
    shen_value fixed = eval(b, "(let N 2 (shen-jit.lambda (X Y) (+ N (* X Y))))");
    CHECK(fixed != SHEN_ERROR);
    shen_value pair[] = {shen_make_fixnum(5), shen_make_fixnum(8)};
    shen_root(b, &fixed);
    CHECK(shen_call(b, fixed, 1, pair) == SHEN_ERROR);
    CHECK(shen_call(b, fixed, 2, pair) == shen_make_fixnum(42));
    CHECK(eval(b, "(define invoke F -> (shen-jit.call F (+ 2 3) (+ 5 3)))") != SHEN_ERROR);
    CHECK(call(b, "invoke", 1, &fixed) == shen_make_fixnum(42));
    shen_unroot(b, 1);
    CHECK(eval(b, "(isolate.spawn from-image 7)") == SHEN_ERROR);
    close_session(b);

    CHECK(call(a, "missing-function", 0, NULL) == SHEN_ERROR);
    CHECK(shen_is_string(a, shen_exception_message(a)));
    CHECK(call(a, "wrap", 1, &input) == SHEN_ERROR);
    CHECK(shen_is_string(a, shen_exception_message(a)));
    CHECK(eval(a, "(shen-jit.exit 7)") == SHEN_ERROR);
    CHECK(shen_is_string(a, shen_exception_message(a)));
    CHECK(eval(a, "(simple-error \"host test\")") == SHEN_ERROR);
    char message[80];
    CHECK(shen_string_copy(a, shen_exception_message(a), message, sizeof message) == 9);
    CHECK(!strcmp(message, "host test"));
    CHECK(eval(a, "(simple-error \"interrupted\")") == SHEN_ERROR && interrupt_id(a) == 0);

    shen_value args[] = {shen_make_fixnum(21), shen_make_string(a, "a\0b", 3)};
    CHECK(args[1] != SHEN_ERROR);
    shen_value result = call(a, "wrap", 2, args);
    CHECK(result != SHEN_ERROR && shen_is_pair(a, result));
    CHECK(shen_head(a, result) == shen_make_fixnum(42));
    shen_value tail = shen_tail(a, result);
    CHECK(shen_is_pair(a, tail) && shen_tail(a, tail) == SHEN_NIL);
    size_t len;
    const char *text = shen_string_bytes(a, shen_head(a, tail), &len);
    CHECK(text && len == 3 && !memcmp(text, "a\0b", 3));

    shen_root(a, &result);
    CHECK(call(a, "shen-jit.mark-toplevel", 0, NULL) == SHEN_TRUE);
    CHECK(eval(a, "(+ 20 22)") == shen_make_fixnum(42));
    CHECK(shen_head(a, result) == shen_make_fixnum(42));
    shen_unroot(a, 1);
    close_session(a);
    CHECK(dlclose(lib) == 0);
    CHECK(signal(SIGINT, old_handler) == SIG_IGN);
    puts("shared library passed");
    return 0;
}
