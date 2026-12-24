/* Independent oracle for both seed-zero hashes over every alignment. */
#define XXH_INLINE_ALL
#include "../vendor/xxhash/xxhash.h"
#include <inttypes.h>
#include <stdio.h>
#include <string.h>

typedef uint64_t (*Hash)(const void *, size_t);

typedef uint64_t (*ShortHash)(size_t, uint64_t);

int verify(Hash hash3, Hash hash64, ShortHash one_word)
{
    static unsigned char input[65536 + 8];
    uint32_t x = 13;
    size_t count = 0;
    for (int pass = 0; pass < 2; pass++) {
        if (pass)
            for (size_t i = 0; i < sizeof input; i++) {
                x = x * 1664525u + 1013904223u;
                input[i] = x >> 24;
            }
        for (size_t i = 0; i < 8; i++)
            for (size_t n = 0; n <= 65536; n++) {
                if (n > 512 && n % 1024 > 1 && n % 1024 != 1023)
                    continue;
                const void *p = input + i;
                uint64_t a = hash3(p, n), b = hash64(p, n);
                uint64_t c = XXH3_64bits(p, n), d = XXH64(p, n, 0);
                if (a != c || b != d) {
                    fprintf(stderr, "pass %d offset %zu length %zu: XXH3 %" PRIx64 "/%" PRIx64
                            ", XXH64 %" PRIx64 "/%" PRIx64 "\n", pass, i, n, a, c, b, d);
                    return 1;
                }
                if (n && n <= 8) {
                    uint64_t word = UINT64_MAX;
                    memcpy(&word, p, n);
                    if (one_word(n, word) != c) {
                        fprintf(stderr, "one-word mismatch at pass %d offset %zu length %zu\n", pass, i, n);
                        return 1;
                    }
                }
                count++;
            }
    }
    fprintf(stderr, "%zu XXH3 and XXH64 rows matched\n", count);
    return 0;
}
