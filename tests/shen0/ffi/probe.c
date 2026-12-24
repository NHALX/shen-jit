#include <stdlib.h>
#include <stdint.h>

typedef uintptr_t word;
typedef word (*six)(word, word, word, word, word, word);
typedef word (*one)(word);

word weighted(word a, word b, word c, word d, word e, word f) {
    return a + 2*b + 3*c + 4*d + 5*e + 6*f;
}

word roundtrip(word a, word b, word c, word d, word e, six callback) {
    if (a != 11 || b != 22 || c != 33 || d != 44 || e != 55) return 1;
    word x = callback((word)weighted, 2, 3, 4, 5, 6);
    return x + callback((word)weighted, 6, 5, 4, 3, 2);
}

word frame(const word *words) {
    return words[0] + words[1];
}

word equal(one a, one b) {
    return a == b && a(UINT64_MAX) == 42;
}

word *create(void) {
    word *handle = malloc(sizeof *handle);
    if (handle) *handle = 42;
    return handle;
}

word finish(word *handle) {
    word error = *handle != 42;
    free(handle);
    return error;
}
