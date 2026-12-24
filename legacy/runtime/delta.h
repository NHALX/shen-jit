/* A release carries the difference between two stripped native binaries.
   Both the packer and the builder check it with the same decoder. */
#ifndef SJ_DELTA_H
#define SJ_DELTA_H

#include <stdbool.h>
#include <stdint.h>
#include <string.h>

#define DELTA_MAGIC "SJRT-END"

typedef struct {
    uint32_t base, delta, size, checksum;
    char magic[8];
} DeltaFooter;

_Static_assert(sizeof(DeltaFooter) == 24, "unexpected runtime footer layout");

static inline uint32_t delta_checksum(const unsigned char *bytes, size_t n)
{
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++)
        h = (h ^ bytes[i]) * 16777619u;
    return h;
}

/* Unsigned base 128, low bits first. Only four bits fit in a fifth byte. */
static inline bool delta_number(const unsigned char **p, const unsigned char *end, uint32_t *value)
{
    *value = 0;
    for (unsigned shift = 0; *p < end; shift += 7) {
        unsigned byte = *(*p)++;
        if (shift == 28 && byte > 15)
            return false;
        *value |= (byte & 127) << shift;
        if (byte < 128)
            return true;
    }
    return false;
}

/* A record is a literal length and those bytes, then a copy length and,
   for a nonempty copy, the zigzag-encoded change in (source - destination).
   Offsets wrap modulo 2^32. Check each resulting span before copying. */
static inline bool apply_delta(const DeltaFooter *h, const unsigned char *base,
                               const unsigned char *delta, unsigned char *out)
{
    const unsigned char *p = delta, *end = p + h->delta;
    uint32_t i = 0, offset = 0;
    while (p < end) {
        uint32_t literal, copy, change;
        if (!delta_number(&p, end, &literal) || literal > (size_t)(end - p) || literal > h->size - i)
            return false;
        memcpy(out + i, p, literal);
        p += literal;
        i += literal;
        if (!delta_number(&p, end, &copy) || copy > h->size - i)
            return false;
        if (!copy)
            break; /* trailing literals */
        if (!delta_number(&p, end, &change))
            return false;
        offset += (change >> 1) ^ -(change & 1u);
        uint32_t at = i + offset;
        if (at > h->base || copy > h->base - at)
            return false;
        memcpy(out + i, base + at, copy);
        i += copy;
    }
    return p == end && i == h->size && delta_checksum(out, i) == h->checksum;
}

#endif
