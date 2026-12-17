/* Calling-convention tests and measurements: loads the lowered
   benchmark programs (tests/bench/programs.kl), checks their results, runs them
   under GC stress and times them. */
#define _DEFAULT_SOURCE /* clock_gettime under -std=c11 with glibc */
#include "../src/runtime/jit.h"
#include "../src/runtime/reader.h"

#include <stdarg.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

static int failures;
#define CHECK(cond)                                                              \
    do {                                                                         \
        if (!(cond)) {                                                           \
            fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #cond); \
            failures++;                                                          \
        }                                                                        \
    } while (0)

static VM *vm;

static V call(const char *name, size_t n, ...)
{
    V args[8];
    va_list ap;
    va_start(ap, n);
    for (size_t i = 0; i < n; i++)
        args[i] = va_arg(ap, V);
    va_end(ap);
    V f = *cell_function(vm, symbol_cell(intern_cstr(vm, name)));
    return jit_call(vm, f, n, args);
}

static bool raised(V v, const char *message)
{
    if (v != V_CLEARED)
        return false;
    V e = vm->exception;
    if (!is_object(e) || obj_type(e) != T_EXCEPTION)
        return false;
    V m = exception_message(vm, e);
    return !message || (string_length(m) == strlen(message) &&
                        memcmp(string_bytes(m), message, strlen(message)) == 0);
}

static long list_length(V l)
{
    long n = 0;
    for (; is_pair(l); l = ptr(l)[1])
        n++;
    return n;
}

static double now(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return t.tv_sec + t.tv_nsec * 1e-9;
}

static void correctness(const char *label)
{
    CHECK(call("fib", 1, fix(20)) == fix(6765));
    CHECK(call("tak", 3, fix(18), fix(12), fix(6)) == fix(7));
    V l = call("iota", 2, fix(30), V_NIL);
    CHECK(list_length(l) == 30);
    vm->stack[vm->top - vm->stack] = l; /* keep it rooted below the next call */
    vm->top++;
    V r = call("nrev", 1, l);
    CHECK(list_length(r) == 30 && ptr(r)[0] == fix(30));
    vm->top--;
    CHECK(call("even?", 1, fix(100001)) == V_FALSE);
    CHECK(call("closure-calls", 1, fix(1000)) == fix(1000));
    CHECK(call("trap-loop", 2, fix(1000), fix(0)) == fix(1000));
    CHECK(call("raise-loop", 2, fix(1000), fix(0)) == fix(1000));
    CHECK(call("deep", 1, fix(100000)) == fix(100000));
    V s = call("catch-deep", 1, fix(1000));
    CHECK(is_object(s) && obj_type(s) == T_STRING && string_length(s) == 6);
    V b = call("big-frame", 5, fix(1), fix(2), fix(3), fix(4), fix(5));
    CHECK(list_length(b) == 3 && fixval(ptr(ptr(ptr(b)[1])[1])[1]) == 10);
    CHECK(call("alloc-loop", 2, fix(2000), V_NIL) == fix(2));
    CHECK(raised(call("wrong-arity", 0), "fib: expected 1 argument, got 2"));
    CHECK(raised(call("not-boolean", 0), NULL));
    V half = call("add-float", 0);
    CHECK(is_object(half) && obj_type(half) == T_FLOAT && float_value(half) == 1.5);
    CHECK(raised(call("overflow", 0), "integer overflow"));
    CHECK(raised(call("deep-raise", 1, fix(10)), "bottom"));
    CHECK(vm->nhandlers == 0);
    printf("%s: correctness checks done (%zu collections so far)\n", label, vm->collections);
}

static V install(const char *text)
{
    Reader r = {vm, text, text + strlen(text), NULL, false};
    V form = reader_read(&r);
    V name = sj_install(vm, form);
    if (!is_symbol(name)) {
        fprintf(stderr, "could not install %s\n", text);
        exit(1);
    }
    return *cell_function(vm, symbol_cell(name));
}

/* Even an empty argument list needs two slots. For an indirect call
   the second holds a live input, including in tail position. */
static void test_call_windows(void)
{
    V thunk = install("[defun answer [code answer 0 2 [42] [[return [const 0]]] []]]");
    install("[defun invoke [code invoke 1 5 [] [[move 4 2] [call-value 2 3 0] [return 2]] []]]");
    install("[defun forward [code forward 1 5 [] [[move 4 2] [tail-call-value 3 0]] []]]");
    CHECK(call("invoke", 1, thunk) == fix(42));
    CHECK(call("forward", 1, thunk) == fix(42));
    CHECK(raised(call("forward", 1, fix(7)), "7 is not a function"));

    const char *bad[] = {
        "[code bad 0 4 [] [[call 2 3 answer 0] [return 2]] []]",
        "[code bad 0 5 [] [[tail-call-value 3 1]] []]",
    };
    for (size_t i = 0; i < sizeof bad / sizeof bad[0]; i++) {
        Reader r = {vm, bad[i], bad[i] + strlen(bad[i]), NULL, false};
        CHECK(raised(sj_install(vm, reader_read(&r)), "call window outside the frame"));
    }
}

/* The loader accepts an ordinary jump back to a label. The first
   vector has room for two fields, the next only for field zero. */
static void test_slot_facts(void)
{
    const char *short_struct = "struct: <<shen.fail!>> is shorter than its struct";
    install("[defun revisit [code revisit 1 6 [0 1 2 false] "
            "[[prim 3 absvector [const 2]] [label 0] "
            "[prim 4 shen-jit.struct-ref 3 [const 0] [const 2]] "
            "[jump-if-false 2 1] [const 2 3] [prim 3 absvector [const 1]] "
            "[jump 0] [label 1] [return 4]] []]]");
    CHECK(raised(call("revisit", 1, V_TRUE), short_struct));

    /* A dynamic name sends the fused test entirely through C. Only
       the fall-through replaces the short vector with a longer one. */
    install("[defun join [code join 1 6 [0 1 2] "
            "[[prim 3 absvector [const 1]] [prim 4 shen-jit.arity? 2 [const 1]] "
            "[jump-if-false 4 0] [prim 3 absvector [const 2]] [label 0] "
            "[prim 5 shen-jit.struct-ref 3 [const 0] [const 2]] [return 5]] []]]");
    CHECK(raised(call("join", 1, intern_cstr(vm, "missing-name")), short_struct));
    V result = call("join", 1, intern_cstr(vm, "revisit"));
    CHECK(result == vm->fail);

    /* Both an explicit loop and a handler can see the slot after a
       write that was absent on the first path to the label. */
    install("[defun again-test [code again-test 1 6 [0 1 2 false] "
            "[[prim 3 absvector [const 2]] [loop 0] "
            "[prim 4 shen-jit.struct-ref 3 [const 0] [const 2]] "
            "[jump-if-false 2 1] [const 2 3] [prim 3 absvector [const 1]] "
            "[again 0] [label 1] [return 4]] []]]");
    CHECK(raised(call("again-test", 1, V_TRUE), short_struct));

    install("[defun caught [code caught 1 6 [0 1 2] "
            "[[prim 3 absvector [const 2]] [jump-if-false 2 0] "
            "[push-handler 0] [prim 3 absvector [const 1]] [prim 4 hd 2] "
            "[pop-handler] [return 4] [label 0] "
            "[prim 5 shen-jit.struct-ref 3 [const 0] [const 2]] [return 5]] []]]");
    CHECK(raised(call("caught", 1, V_TRUE), short_struct));
    result = call("caught", 1, V_FALSE);
    CHECK(result == vm->fail);
}

/* A reference in temporary code must not reserve a permanent global.
   Both the failed read and the skipped assignment compile before binding. */
static void test_late_global(void)
{
    const char *text = "[code late 1 4 [late-global] [[jump-if-false 2 0] "
                       "[prim 3 set [const 0] 2] [return 3] [label 0] "
                       "[prim 3 value [const 0]] [return 3]] []]";
    Reader r = {vm, text, text + strlen(text), NULL, false};
    size_t before = vm->program->nglobals;
    V f = sj_install(vm, reader_read(&r));
    vm_root(vm, &f);
    V arg = V_FALSE;
    CHECK(raised(jit_call(vm, f, 1, &arg), "late-global has no value"));
    CHECK(vm->program->nglobals == before);
    CHECK(vm_collect(vm, 0));
    arg = V_TRUE;
    CHECK(jit_call(vm, f, 1, &arg) == V_TRUE);
    CHECK(vm->program->nglobals == before + 1);
    V name = symbol_find(vm, "late-global", 11);
    CHECK(is_symbol(name) && global_value(vm, name) == V_TRUE);
    *global_slot(vm, name) = fix(73);
    CHECK(vm_collect(vm, 0));
    arg = V_FALSE;
    CHECK(jit_call(vm, f, 1, &arg) == fix(73));
    vm_unroot(vm, 1);
}

static void test_reinstall(void)
{
    const char *leaf = "[defun add3 [code add3 1 4 [3] [[prim 3 + 2 [const 0]] [return 3]] [] [[x] [+ x 3]]]]";
    V first = install(leaf);
    CHECK(call("add3", 1, fix(5)) == fix(8));
    V *old = ptr(ptr(first)[CLO_CODE]);
    CHECK(old[CODE_NATIVE]);
    size_t count = vm->program->consts.count;
    for (int i = 0; i < 8; i++) {
        V next = install(leaf);
        V *code = ptr(ptr(next)[CLO_CODE]);
        CHECK(next != first && code[CODE_INLINE] != old[CODE_INLINE]);
        CHECK(code[CODE_NATIVE] == old[CODE_NATIVE]);
        CHECK(code[CODE_BYTECODE] == old[CODE_BYTECODE] && code[CODE_CBASE] == old[CODE_CBASE]);
        CHECK(call("add3", 1, fix(6)) == fix(9));
    }
    CHECK(vm->program->consts.count == count); /* reuse takes no slots */

    /* A new inline body needs permanent space even when the executable
       part is shared. Failed promotion must leave the old definition live. */
    Program *p = vm->program;
    V *cell = cell_function(vm, symbol_cell(old[CODE_NAME]));
    V current = *cell;
    Reader reader = {vm, leaf, leaf + strlen(leaf), NULL, false};
    V form = reader_read(&reader);
    V *end = p->space.end;
    p->space.end = p->space.objects_next;
    V failed = sj_install(vm, form);
    p->space.end = end;
    CHECK(raised(failed, "out of memory add3"));
    CHECK(*cell == current && p->consts.count == count);
    CHECK(vm_collect(vm, 0));
    CHECK(p->owned[old[CODE_CBASE]] == PROGRAM && *ra_at(&p->consts, old[CODE_CBASE]) == fix(3));
    CHECK(call("add3", 1, fix(6)) == fix(9));
    V *retried = ptr(ptr(install(leaf))[CLO_CODE]);
    CHECK(retried[CODE_NATIVE] == old[CODE_NATIVE] && retried[CODE_CBASE] == old[CODE_CBASE]);

    /* Nor do identical leaves of several sizes, reinstalled in turn. */
    const char *leaves[] = {
        "[defun lc1 [code lc1 1 4 [3] [[prim 3 + 2 [const 0]] [return 3]] []]]",
        "[defun lc2 [code lc2 1 4 [4] [[prim 3 + 2 [const 0]] [return 3]] []]]",
        "[defun lc3 [code lc3 1 4 [5 6 7] [[prim 3 + 2 [const 0]] [return 3]] []]]",
    };
    for (int i = 0; i < 3; i++)
        install(leaves[i]);
    count = vm->program->consts.count;
    for (int round = 0; round < 20; round++)
        for (int i = 0; i < 3; i++)
            install(leaves[i]);
    CHECK(vm->program->consts.count == count);
    CHECK(call("lc3", 1, fix(1)) == fix(6));

    /* A change to either a constant or an instruction needs fresh code. */
    install("[defun add3 [code add3 1 4 [4] [[prim 3 + 2 [const 0]] [return 3]] []]]");
    CHECK(call("add3", 1, fix(5)) == fix(9));
    install("[defun add3 [code add3 1 4 [4] [[prim 3 - 2 [const 0]] [return 3]] []]]");
    CHECK(call("add3", 1, fix(5)) == fix(1));
    V arg = fix(5);
    CHECK(jit_call(vm, first, 1, &arg) == fix(8));

    /* Equal string literals in two installations are different objects. */
    const char *literal = "[defun text1 [code text1 0 2 [\"text\"] [[return [const 0]]] []]]";
    install(literal);
    V text = call("text1", 0);
    install(literal);
    CHECK(text != call("text1", 0));

    /* Without an inline body the entire code object can stay. A tail
       call to another function still needs its own body. */
    const char *plain = "[defun id1 [code id1 1 3 [] [[return 2]] []]]";
    V f = install(plain);
    V g = install(plain);
    CHECK(f != g && ptr(f)[CLO_CODE] == ptr(g)[CLO_CODE]);
    const char *caller = "[defun via [code via 1 6 [] [[move 5 2] [tail-call 3 id1 1]] []]]";
    f = install(caller);
    CHECK(call("via", 1, fix(6)) == fix(6));
    g = install(caller);
    CHECK(ptr(f)[CLO_CODE] != ptr(g)[CLO_CODE] && !ptr(ptr(g)[CLO_CODE])[CODE_NATIVE]);

    /* The back edge stays direct across identical installations. A real
       change must still redirect the self calls of both old closures. */
    const char *loop = "[defun down [code down 1 4 [0 1] [[prim 3 = 2 [const 0]] "
                       "[jump-if-false 3 0] [return 2] [label 0] [prim 2 - 2 [const 1]] [tail-call 0 down 1]] []]]";
    f = install(loop);
    CHECK(call("down", 1, fix(4)) == fix(0));
    g = install(loop);
    CHECK(f != g && ptr(f)[CLO_CODE] == ptr(g)[CLO_CODE]);
    CHECK(call("down", 1, fix(4)) == fix(0));
    install("[defun down [code down 1 3 [] [[return 2]] []]]");
    CHECK(jit_call(vm, f, 1, &arg) == fix(4));
    CHECK(jit_call(vm, g, 1, &arg) == fix(4));

    /* A tail call through the name must see the new procedure in slot 1. */
    const char *who = "[defun who [code who 1 4 [0] [[prim 3 = 2 [const 0]] "
                      "[jump-if-false 3 0] [return 1] [label 0] [const 2 0] [tail-call 0 who 1]] []]]";
    f = install(who);
    CHECK(call("who", 1, fix(0)) == f);
    g = install(who);
    CHECK(jit_call(vm, f, 1, &arg) == g);
}

static void timed(const char *what, double calls, V result, double start)
{
    double t = now() - start;
    char shown[32];
    if (result == V_CLEARED)
        snprintf(shown, sizeof shown, "raised!");
    else if (is_fix(result))
        snprintf(shown, sizeof shown, "= %lld", (long long)fixval(result));
    else if (is_boolean(result))
        snprintf(shown, sizeof shown, "= %s", result == V_TRUE ? "true" : "false");
    else
        snprintf(shown, sizeof shown, "list of %ld", list_length(result));
    printf("  %-34s %8.3f s  %7.2f ns/call  %s\n", what, t, t / calls * 1e9, shown);
}

static void measurements(void)
{
    printf("measurements (ARM64):\n");
    double t;
    t = now();
    timed("fib 30", 2692537, call("fib", 1, fix(30)), t);
    t = now();
    timed("tak 24 16 8 (x1)", 1, call("tak", 3, fix(24), fix(16), fix(8)), t);
    t = now();
    timed("even?/odd? 10^7 tail calls", 1e7, call("even?", 1, fix(10000000)), t);
    t = now();
    timed("closure calls 10^7", 1e7, call("closure-calls", 1, fix(10000000)), t);
    V l = call("iota", 2, fix(30), V_NIL);
    vm->stack[vm->top - vm->stack] = l;
    vm->top++;
    t = now();
    timed("nrev 30 x 10^5 (496 calls each)", 496e5, call("nrev-loop", 3, fix(100000), l, V_NIL), t);
    vm->top--;
    t = now();
    timed("trap-error, no raise, 10^6", 1e6, call("trap-loop", 2, fix(1000000), fix(0)), t);
    t = now();
    timed("trap-error, raise, 10^6", 1e6, call("raise-loop", 2, fix(1000000), fix(0)), t);
    t = now();
    timed("non-tail recursion 10^6 deep", 1e6, call("deep", 1, fix(1000000)), t);
    printf("  stack grew to %zu slots; %zu collections\n", vm->stack_words, vm->collections);
}

int main(int argc, char **argv)
{
    const char *path = argc > 1 ? argv[1] : "bench/programs.sbc";
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "cannot open %s\n", path);
        return 1;
    }
    static char text[1 << 20];
    size_t len = fread(text, 1, sizeof text, f);
    fclose(f);

    vm = vm_create(1 << 16, 1 << 16);
    if (!vm || !jit_init(vm)) {
        fprintf(stderr, "cannot create the VM\n");
        return 1;
    }
    vm->max_words = (size_t)1 << 27; /* 1 GiB: a bug may allocate without end */
    LoadStats stats = {0};
    const char *error = NULL;
    if (!load_stage0(vm, text, len, &stats, &error)) {
        fprintf(stderr, "load failed: %s\n", error);
        return 1;
    }
    correctness("normal");
    vm->stress = true;
    correctness("GC stress");
    test_call_windows();
    test_slot_facts();
    test_late_global();
    test_reinstall();
    vm->stress = false;
    vm_collect(vm, 0);
    jit_destroy(vm);
    vm_destroy(vm);
    if (argc > 2 && strcmp(argv[2], "--measure") == 0) {
        /* Measure with the specified 32 MiB semispaces, twice: the first
           run includes one-time stack growth. */
        vm = vm_create(1 << 22, 1 << 16);
        if (!vm || !jit_init(vm) || !load_stage0(vm, text, len, &stats, &error))
            return 1;
        measurements();
        measurements();
        jit_destroy(vm);
        vm_destroy(vm);
    }
    if (failures) {
        fprintf(stderr, "%d check(s) failed\n", failures);
        return 1;
    }
    puts("jit tests passed");
    return 0;
}
