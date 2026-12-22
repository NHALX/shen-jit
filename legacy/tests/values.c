/* Object boundaries and active edges, including sizes too large to allocate. */
#include "legacy/runtime/ops.h"

static void row(V h)
{
    size_t first, count;
    obj_values(h, &first, &count);
    V words[] = {h, is_header(h) ? obj_words(h) : 2, first, count, tag3(h),
                 is_ptr(h), (uintptr_t)ptr(h), hdr_type(h), hdr_size(h),
                 is_fix(h), is_fix(h) ? (V)fixval(h) : 0};
    if (fwrite(words, sizeof words, 1, stdout) != 1)
        exit(1);
}

int main(void)
{
    V sizes[] = {0, 1, 7, 8, 9, 256, HEADER_SIZE_LIMIT - 1};
    for (unsigned t = 0; t < 16; t++) {
        for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++) {
            V h = HEADER(t, sizes[i]);
            row(h);
            if (t == T_VECTOR || t == T_BYTES)
                row(h | SHARED_BIT);
        }
    }
    for (unsigned tag = 0; tag < TAG_HEADER; tag++)
        row(0x123456789abcdef0 | tag);
    row(fix(FIX_MIN));
    row(fix(FIX_MAX));
    row(fix(-1));
    row(V_NIL);
    row(V_CLEARED);
    row(PVAR_TAG | (PVAR_MAX_OFFSET << 8));
    return 0;
}
