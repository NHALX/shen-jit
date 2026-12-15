/* rusage OUT COMMAND [ARG...]: runs COMMAND and writes to OUT how it ended, its wall time in
   nanoseconds, its CPU time in microseconds and its peak resident set as getrusage gives it
   (KiB on Linux, bytes on macOS). releases.py measures through it rather than forking from
   Python: on Linux a child's peak starts from the size of the process that forks it, and a
   Python process is larger than shen-jit's startup, while this one is small. */
#include <stdio.h>
#include <sys/resource.h>
#include <sys/types.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int main(int argc, char **argv) {
    struct timespec start, end;
    struct rusage usage;
    int status;
    pid_t pid;
    FILE *out;

    if (argc < 3) {
        fputs("usage: rusage OUT COMMAND [ARG...]\n", stderr);
        return 2;
    }
    clock_gettime(CLOCK_MONOTONIC, &start);
    pid = fork();
    if (pid < 0) {
        perror("fork");
        return 2;
    }
    if (pid == 0) {
        execvp(argv[2], argv + 2);
        perror(argv[2]);
        _exit(127);
    }
    if (wait4(pid, &status, 0, &usage) < 0) {
        perror("wait4");
        return 2;
    }
    clock_gettime(CLOCK_MONOTONIC, &end);
    out = fopen(argv[1], "w");
    if (!out) {
        perror(argv[1]);
        return 2;
    }
    fprintf(out, "%d %lld %lld %ld\n",
            WIFEXITED(status) ? WEXITSTATUS(status) : -WTERMSIG(status),
            (long long)(end.tv_sec - start.tv_sec) * 1000000000LL + (end.tv_nsec - start.tv_nsec),
            (long long)(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) * 1000000LL
                + usage.ru_utime.tv_usec + usage.ru_stime.tv_usec,
            (long)usage.ru_maxrss);
    return fclose(out) == 0 ? 0 : 2;
}
