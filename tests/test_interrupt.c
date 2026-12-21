/* A single-threaded host. The first timer tick sends Ctrl-C, the second bounds a missed interrupt. */
#define _POSIX_C_SOURCE 200809L
#include "shen-jit.h"
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <string.h>
#include <sys/time.h>
#include <unistd.h>

#define CHECK(cond) do {                                                       \
    if (!(cond)) {                                                             \
        fprintf(stderr, "%s:%d: CHECK failed: %s\n", __FILE__, __LINE__, #cond); \
        return 1;                                                              \
    }                                                                          \
} while (0)

static _Atomic(shen_vm *) active;
static volatile sig_atomic_t sent, wake_fd = -1;

static void interrupt(int sig)
{
    (void)sig;
    shen_jit_interrupt(atomic_load(&active));
}

static void tick(int sig)
{
    (void)sig;
    if (sent)
        _exit(124);
    sent = 1;
    raise(SIGINT);
    if (wake_fd >= 0 && write(wake_fd, "A", 1) != 1)
        _exit(125);
}

int main(int argc, char **argv)
{
    CHECK(argc == 2);
    shen_vm *vm = shen_jit_open(argv[1]);
    CHECK(vm && (*vm)->version == SHEN_API_VERSION);
    shen_jit_interrupt(NULL); /* Resolve any lazy binding outside the signal handler. */
    atomic_store(&active, vm);
    struct sigaction sa = {0}, old, old_alarm;
    sigemptyset(&sa.sa_mask);
    sa.sa_handler = interrupt;
    CHECK(sigaction(SIGINT, &sa, &old) == 0);
    sa.sa_handler = tick;
    CHECK(sigaction(SIGALRM, &sa, &old_alarm) == 0);

    /* Before opt-in, SIGINT during a read must leave it waiting for the timer's byte. */
    int fd[2];
    CHECK(pipe(fd) == 0 && dup2(fd[0], STDIN_FILENO) == STDIN_FILENO);
    if (fd[0] != STDIN_FILENO)
        close(fd[0]);
    const struct itimerval timer = {{5, 0}, {0, 100000}}, off = {0};
    wake_fd = fd[1];
    CHECK(setitimer(ITIMER_REAL, &timer, NULL) == 0);
    CHECK(shen_jit_eval(vm, "(read-byte (stinput))") == shen_make_fixnum('A'));
    CHECK(sent && setitimer(ITIMER_REAL, &off, NULL) == 0);
    wake_fd = -1;

    /* Force compilation without checks. Enabling may collect, and even a cached
       procedure must pick up the new checks when next called. */
    CHECK(shen_jit_eval(vm, "(define spin N -> (if (= N -1) 42 (spin (+ N 1))))") != SHEN_ERROR);
    shen_value stop = shen_make_fixnum(-1), zero = shen_make_fixnum(0);
    CHECK(shen_jit_call(vm, "spin", 1, &stop) == shen_make_fixnum(42));
    shen_value spin = shen_function(vm, "spin");
    CHECK(spin != SHEN_NONE);
    shen_root(vm, &spin);
    shen_jit_enable_interrupts(vm);
    shen_jit_enable_interrupts(vm);
    CHECK(raise(SIGINT) == 0); /* An idle request must not cancel the next call. */
    CHECK(shen_jit_eval(vm, "(define ping N -> (if (= N -1) (ping 0) (pong (+ N 1))))"
                            "(define pong N -> (if (= N -1) (pong 0) (ping (+ N 1))))") != SHEN_ERROR);
    for (int i = 0; i < 5; i++) {
        sent = 0;
        CHECK(setitimer(ITIMER_REAL, &timer, NULL) == 0);
        shen_value result;
        if (i == 0)
            result = shen_call(vm, spin, 1, &zero);
        else if (i == 1)
            result = shen_jit_call(vm, "spin", 1, &zero);
        else if (i == 2)
            result = shen_jit_eval(vm, "(trap-error (spin 0) (/. E caught))");
        else if (i == 3)
            result = shen_jit_call(vm, "ping", 1, &zero);
        else
            result = shen_jit_eval(vm, "(read-byte (stinput))");
        CHECK(sent && result == SHEN_ERROR);
        char message[80];
        CHECK(shen_string_copy(vm, shen_exception_message(vm), message, sizeof message) > 0);
        CHECK(!strcmp(message, "interrupted"));
        CHECK(shen_jit_eval(vm, "(+ 20 22)") == shen_make_fixnum(42));
        CHECK(setitimer(ITIMER_REAL, &off, NULL) == 0);
    }
    shen_unroot(vm, 1);
    close(fd[1]);
    atomic_store(&active, NULL);
    CHECK(sigaction(SIGALRM, &old_alarm, NULL) == 0);
    CHECK(sigaction(SIGINT, &old, NULL) == 0);
    shen_jit_close(vm);
    puts("shared library interrupts passed");
    return 0;
}
