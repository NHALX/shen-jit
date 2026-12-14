/* Test Windows heap growth without depending on the machine's commit limit. */
#define WIN32_LEAN_AND_MEAN
#include "../src/runtime/win32.h"
#include <windows.h>

static bool reserved(void *p)
{
    MEMORY_BASIC_INFORMATION info;
    return VirtualQuery(p, &info, sizeof info) && info.State == MEM_RESERVE;
}

int main(void)
{
    SYSTEM_INFO info;
    GetSystemInfo(&info);
    size_t page = info.dwPageSize;
    size_t old = page + 8, want = 4 * page + 8;
    unsigned char *a = win_reserve(want), *b = win_reserve(want), *c = win_reserve(3 * page);
    if (!a || !b || !c || !win_commit(a, old) || !win_commit(b, old) || !win_commit(c, old))
        return 1;
    a[old - 1] = b[old - 1] = c[old - 1] = 42;

    /* The third reservation is deliberately too short. Both earlier
       ranges must roll back without losing their partial last page. */
    if (win_grow_heap(a, b, c, old, want) || !reserved(a + 2 * page) || !reserved(b + 2 * page) ||
        !reserved(c + 2 * page) || a[old - 1] != 42 || b[old - 1] != 42 || c[old - 1] != 42)
        return 1;

    /* Retry within the page, then cross it by one word. */
    if (!win_grow_heap(a, b, c, old, 2 * page) || !reserved(a + 2 * page) ||
        !win_grow_heap(a, b, c, 2 * page, 2 * page + 8))
        return 1;
    a[2 * page] = b[2 * page] = c[2 * page] = 1;

    /* A partial trim leaves a mixture of reserved and committed pages.
       Growing all three prefixes again must preserve the live bytes. */
    if (!win_decommit(a + 2 * page, 8) || !reserved(a + 2 * page) ||
        !win_grow_heap(a, b, c, 2 * page, 2 * page + 8) ||
        a[2 * page] != 0 || b[2 * page] != 1 || c[2 * page] != 1 ||
        a[old - 1] != 42 || b[old - 1] != 42 || c[old - 1] != 42)
        return 1;
    win_release(a);
    win_release(b);
    win_release(c);
    puts("Windows heap growth tests passed");
    return 0;
}
