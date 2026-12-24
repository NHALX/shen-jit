#include "example.h"
#include "second.h"
#include <assert.h>
#include <stdio.h>
#include <time.h>

int main(void)
{
    void *rt, *other;
    int64_t out = -1;
    clock_t start = clock();
    for (int i = 0; i < 40; i++) {
        assert(!example_open(&rt));
        assert(example_open(&other) == 2);
        assert(!example_add(rt, -(INT64_C(1) << 61), 0, &out));
        assert(out == -(INT64_C(1) << 61));
        assert(example_add(rt, INT64_C(1) << 61, 0, &out) == 5);
        assert(!example_add(rt, -1, 43, &out) && out == 42);
        assert(example_add(rt, INT64_MAX, 1, &out) == 5 && out == 42);
        assert(example_symbol(rt, &out) == 7 && out == 42);
        assert(!example_next(rt, 40, &out) && out == 40);
        assert(example_check(rt, -1, &out) == 6 && out == 40);
        assert(!example_check(rt, 1, &out) && out == 1);
        assert(!example_next(rt, 2, &out) && out == 42);
        assert(!example_close(rt));
    }
    /* Two libraries in one process keep separate sessions and globals. */
    assert(!example_open(&rt) && !second_open(&other));
    assert(!example_next(rt, 40, &out) && out == 40);
    assert(!second_next(other, 2, &out) && out == 2);
    /* C from the system library, then from one beside this library. */
    assert(!example_magnitude(rt, -42, &out) && out == 42);
    assert(!second_answer(other, &out) && out == 42);
    assert(!example_close(rt));
    assert(!second_next(other, 2, &out) && out == 4);
    assert(!second_close(other));
    printf("closed session %.2f ms\n", (clock() - start) * 1000.0 / (40 * CLOCKS_PER_SEC));
    assert(!example_open(&rt));
    start = clock();
    for (int i = 0; i < 100000; i++)
        assert(!example_add(rt, 20, 22, &out) && out == 42);
    printf("closed call %.0f ns\n", (clock() - start) * 1e4 / CLOCKS_PER_SEC);
    assert(!example_close(rt));
    return 0;
}
