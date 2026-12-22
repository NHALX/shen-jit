#include "example.h"
#include <assert.h>
#include <stdio.h>
#include <time.h>

int main(void)
{
    void *rt, *other;
    int64_t out = -1;
    clock_t start = clock();
    for (int i = 0; i < 40; i++) {
        assert(!shen_library_open(&rt));
        assert(shen_library_open(&other) == 2);
        assert(!shen_export_add(rt, -(INT64_C(1) << 61), 0, &out));
        assert(out == -(INT64_C(1) << 61));
        assert(shen_export_add(rt, INT64_C(1) << 61, 0, &out) == 5);
        assert(!shen_export_add(rt, -1, 43, &out) && out == 42);
        assert(shen_export_add(rt, INT64_MAX, 1, &out) == 5 && out == 42);
        assert(shen_export_symbol(rt, &out) == 7 && out == 42);
        assert(!shen_export_next(rt, 40, &out) && out == 40);
        assert(shen_export_check(rt, -1, &out) == 6 && out == 40);
        assert(!shen_export_check(rt, 1, &out) && out == 1);
        assert(!shen_export_next(rt, 2, &out) && out == 42);
        assert(!shen_library_close(rt));
    }
    printf("closed session %.2f ms\n", (clock() - start) * 1000.0 / (40 * CLOCKS_PER_SEC));
    assert(!shen_library_open(&rt));
    start = clock();
    for (int i = 0; i < 100000; i++)
        assert(!shen_export_add(rt, 20, 22, &out) && out == 42);
    printf("closed call %.0f ns\n", (clock() - start) * 1e4 / CLOCKS_PER_SEC);
    assert(!shen_library_close(rt));
    return 0;
}
