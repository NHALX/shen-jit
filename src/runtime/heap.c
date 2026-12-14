/* Memory: the VM context, root arrays, the guest stack and the semispace
   copying collector (docs/design.md, "Collection"). */
#define _DEFAULT_SOURCE /* clock_gettime and MAP_ANON under -std=c11 with glibc */
#include "vm.h"

#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <sys/mman.h>
#endif
#include <time.h>

static void fatal(const char *message)
{
    fprintf(stderr, "shen-jit: %s\n", message);
    abort();
}

/* A large object's block (vm.h). */
typedef struct Large {
    uint64_t *object;
    size_t words;
    bool reached, spare;
} Large;

static void fill_cleared(V *from, V *to)
{
    for (V *p = from; p < to; p++)
        *p = V_CLEARED;
}

/* The heap is three regions in one block of reserved address space, which takes
   no memory until it is committed and used. So growing commits more of each, and
   nothing moves. A process limited in address space reserves less, and one that
   starts with larger semispaces reserves that. On macOS each process's start
   takes longer with the size: 1.8 ms at 1 TiB each, 0.1 at this. Each starts a
   little past the last one's reservation, so that their addresses differ in their
   low bits: with those equal, collections took up to half as long again on a
   Ryzen 5 5600X.

   New objects always go in the area, and what a collection keeps goes back and
   forth between the two spaces. So the memory written to is the same each time,
   and stays in the cache, where two semispaces taking turns would be twice as
   much. The area lies between the spaces, so that one range holds what a
   collection may move, and not where it copies to: the collector need not know. */
#define RESERVED_WORDS ((size_t)1 << 33) /* 64 GiB for each region */
/* An isolate's (isolate.c): reserving and releasing the builder's took about 200 us of each
   spawn, and this about 30 (measured on macOS, 2026-11-12). */
#define ISOLATE_RESERVED_WORDS ((size_t)1 << 30) /* 8 GiB */
#define STAGGER_WORDS (((size_t)33 << 17) + (1 << 13)) /* 33 MiB and 64 KiB, so whole pages */
#define HEAP_BYTES(words) ((3 * (words) + 2 * STAGGER_WORDS) * sizeof(uint64_t))

static uint64_t *reserve_heap(size_t min_words, size_t most_words, size_t *words)
{
    for (*words = min_words > most_words ? min_words : most_words; *words >= min_words; *words /= 2) {
#ifdef _WIN32
        void *p = win_reserve(HEAP_BYTES(*words));
        if (p)
            return p;
#else
        void *p = mmap(NULL, HEAP_BYTES(*words), PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
        if (p != MAP_FAILED) {
#ifdef MADV_HUGEPAGE
            /* Touching fresh small pages costs about as much as allocating
               on them. Without this, Linux may not give huge pages at all. */
            madvise(p, HEAP_BYTES(*words), MADV_HUGEPAGE);
#endif
            return p;
        }
#endif
    }
    return NULL;
}

static bool commit_space(uint64_t *space, size_t words)
{
#ifdef _WIN32
    return win_commit(space, words * sizeof(uint64_t));
#else
    return mprotect(space, words * sizeof(uint64_t), PROT_READ | PROT_WRITE) == 0;
#endif
}

static bool commit_regions(uint64_t *space, uint64_t *area, uint64_t *other, size_t words)
{
    return commit_space(space, words) && commit_space(area, words) && commit_space(other, words);
}

#ifdef _WIN32
/* Always back enough of both copying spaces to evacuate the entire area
   plus the survivors. No collection has to acquire memory to start. */
bool vm_commit_heap(VM *vm, size_t words)
{
    if (words <= vm->committed_words)
        return true;
    if (!win_grow_heap(vm->space, vm->area, vm->other, vm->committed_words * sizeof(V), words * sizeof(V)))
        return false;
    vm->committed_words = words;
    return true;
}

/* Extend all three prefixes together without moving the collection
   threshold. Double to bound the number of trips through VirtualAlloc. */
static bool extend_area(VM *vm, size_t words)
{
    size_t room = (size_t)(vm->hlimit - vm->hp);
    if (words <= room || words - room > vm->deferred_words)
        return false;
    size_t added = vm->committed_words;
    if (added > vm->space_words - vm->committed_words)
        added = vm->space_words - vm->committed_words;
    if (added < words - room)
        added = words - room;
    if (!vm_commit_heap(vm, vm->committed_words + added))
        return false;
    if (added > vm->deferred_words)
        added = vm->deferred_words;
    vm->hlimit += added;
    vm->deferred_words -= added;
    return true;
}
#endif

/* On Windows extend_area backs the new room only as allocations need it.
   Image copies still request their full destination through vm_commit_heap. */
static void grow_heap(VM *vm, size_t words)
{
#ifndef _WIN32
    if (!commit_regions(vm->space, vm->area, vm->other, words))
        return;
#endif
    vm->space_words = words;
    vm_fresh_area(vm);
}

static void area_limit(VM *vm, size_t room)
{
#ifdef _WIN32
    size_t backed = vm->committed_words - (size_t)(vm->live_end - vm->space);
    vm->deferred_words = room > backed ? room - backed : 0;
    room -= vm->deferred_words;
#endif
    vm->hlimit = vm->area + room;
}

/* Allow four words for new allocations per word copied or scanned. */
size_t vm_semispace_for(size_t live_words) { return live_words * 5; }

/* Empties the area, whose room is what the space's contents leave of a semispace. */
void vm_fresh_area(VM *vm)
{
    vm->hp = vm->area_from = vm->area;
    area_limit(vm, vm->space_words - (size_t)(vm->live_end - vm->space));
}

/* The VM, its global slots and its guest stack share one reservation.
   Each grows into fresh pages without moving addresses held by the JIT. */
#define MAX_STACK_WORDS ((size_t)1 << 27) /* 1 GiB */
#define MAX_GLOBALS ((size_t)1 << 24)
/* Clear slots in small batches so a new isolate usually stays in the
   VM's first page. The backing still grows in 64 KiB increments. */
#define GLOBALS_STEP 256

static size_t page_round(size_t bytes) { return (bytes + 65535) & ~(size_t)65535; }

bool vm_globals_commit(VM *vm, size_t n)
{
    if (n <= vm->globals_committed)
        return true;
    if (n > MAX_GLOBALS)
        return false;
    size_t want = (n + GLOBALS_STEP - 1) / GLOBALS_STEP * GLOBALS_STEP;
    if (want > MAX_GLOBALS)
        want = MAX_GLOBALS;
    size_t from = page_round(offsetof(VM, globals) + vm->globals_committed * sizeof(V));
    size_t to = page_round(offsetof(VM, globals) + want * sizeof(V));
    if (to > from && !commit_space((uint64_t *)((char *)vm + from), (to - from) / sizeof(uint64_t)))
        return false;
    fill_cleared(vm->globals + vm->globals_committed, vm->globals + want);
    vm->globals_committed = want;
    return true;
}

static VM *vm_block(void)
{
    size_t offset = page_round(offsetof(VM, globals) + MAX_GLOBALS * sizeof(V));
    size_t bytes = offset + MAX_STACK_WORDS * sizeof(V);
#ifdef _WIN32
    VM *vm = win_reserve(bytes);
#else
    VM *vm = mmap(NULL, bytes, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    if (vm == MAP_FAILED)
        vm = NULL;
#endif
    if (!vm)
        return NULL;
    if (!commit_space((uint64_t *)vm, page_round(offsetof(VM, globals)) / sizeof(uint64_t))) {
#ifdef _WIN32
        win_release(vm);
#else
        munmap(vm, bytes);
#endif
        return NULL;
    }
    memset(vm, 0, offsetof(VM, globals)); /* fresh pages are zero; this says so */
    vm->block_bytes = bytes;
    vm->stack = (V *)((char *)vm + offset);
    vm->stack_max_words = MAX_STACK_WORDS;
    return vm;
}

/* Fresh pages scan as fixnum zero. Commit only new pages, leaving
   any partial page at the end of the old prefix intact. */
bool vm_stack_grow(VM *vm, size_t need_words)
{
    size_t want = vm->stack_words ? vm->stack_words : need_words;
    if (!want || need_words > vm->stack_max_words)
        return false;
    while (want < need_words)
        want *= 2;
    if (want > vm->stack_max_words)
        want = vm->stack_max_words;
    size_t from = page_round(vm->stack_words * sizeof(V)) / sizeof(V);
    size_t to = page_round(want * sizeof(V)) / sizeof(V);
    if (to > from && !commit_space(vm->stack + from, to - from))
        return false;
    vm->stack_words = want;
    return true;
}

#ifdef __APPLE__
/* Reserving and releasing 24 GiB costs tens of microseconds on macOS.
   A worker that never collected has written only to the allocation area.
   Clear that entire prefix before publishing the mapping. No VM, global,
   stack, large block or thread is reused. */
static bool keep_isolate_heap(VM *vm)
{
    if (vm->collections || vm->space_words != ISOLATE_HEAP_WORDS ||
        vm->reserved_words != ISOLATE_RESERVED_WORDS || vm_is_builder(vm) ||
        __atomic_load_n(&vm->program->spare_heap, __ATOMIC_RELAXED))
        return false;
    memset(vm->area, 0, vm->space_words * sizeof(V));
    uint64_t *empty = NULL;
    return __atomic_compare_exchange_n(&vm->program->spare_heap, &empty, vm->space, false,
                                       __ATOMIC_RELEASE, __ATOMIC_RELAXED);
}

static void release_spare_heap(Program *p)
{
    uint64_t *base = __atomic_exchange_n(&p->spare_heap, NULL, __ATOMIC_ACQUIRE);
    if (base)
        munmap(base, HEAP_BYTES(ISOLATE_RESERVED_WORDS));
}
#endif

/* The heap and stack of a new VM, whose program is set. */
static VM *vm_heap(VM *vm, size_t semispace_words, size_t stack_words, size_t reserved_words)
{
    if (!vm->space)
        vm->space = reserve_heap(semispace_words, reserved_words, &vm->reserved_words);
    vm->area = vm->space ? vm->space + vm->reserved_words + STAGGER_WORDS : NULL;
    vm->other = vm->space ? vm->area + vm->reserved_words + STAGGER_WORDS : NULL;
    size_t initial = semispace_words;
#ifdef _WIN32
    if (initial > (1 << 17))
        initial = 1 << 17; /* 1 MiB per region until the program needs more */
#endif
    /* An isolate numbering a global meanwhile commits this one's slot too, under the isolates' lock
       (isolates_commit_globals), once this context is listed. */
    if (!vm->space || !vm_stack_grow(vm, stack_words) ||
        !vm_globals_commit(vm, __atomic_load_n(&vm->program->nglobals, __ATOMIC_ACQUIRE)) ||
        !commit_regions(vm->space, vm->area, vm->other, initial)) {
        vm_destroy(vm);
        return NULL;
    }
#ifdef _WIN32
    vm->committed_words = initial;
#endif
    vm->space_words = semispace_words;
    vm->live_end = vm->space;
    vm_fresh_area(vm);
    vm->fp = vm->top = vm->stack;
    vm_set_limit(vm, vm->stack);
    vm->exception = V_NIL;
    vm->api = ffi_api();
    vm->fail = V_NIL;
    vm->chars = V_NIL;
    vm->messages = V_NIL;
    vm->trace = V_NIL;
    vm->dead = V_NIL;
    vm->trace_floor = SIZE_MAX;
    return vm;
}

VM *vm_create(size_t semispace_words, size_t stack_words)
{
    VM *vm = vm_block();
    if (!vm)
        return NULL;
    /* A VM made here owns a program of its own, as the builder does. */
    if (!(vm->program = calloc(1, sizeof *vm->program)) || !program_init(&vm->program->space)) {
        vm_destroy(vm);
        return NULL;
    }
    vm->program->owner = vm;
    vm->program->nglobals = 1;
    return vm_heap(vm, semispace_words, stack_words, RESERVED_WORDS);
}

/* A context of a program another VM owns: an isolate's (isolate.c). It may not define. */
VM *vm_create_context(Program *program, size_t semispace_words, size_t stack_words)
{
    VM *vm = vm_block();
    if (!vm)
        return NULL;
    vm->program = program;
#ifdef __APPLE__
    if (semispace_words == ISOLATE_HEAP_WORDS) {
        vm->space = __atomic_exchange_n(&program->spare_heap, NULL, __ATOMIC_ACQUIRE);
        vm->reserved_words = ISOLATE_RESERVED_WORDS;
    }
#endif
    return vm_heap(vm, semispace_words, stack_words, ISOLATE_RESERVED_WORDS);
}

static void ra_free(RootArray *ra)
{
    for (size_t i = 0; i < ra->nchunks; i++)
        free(ra->chunks[i]);
    free(ra->chunks);
    for (size_t i = 0; i < ra->nretired; i++)
        free(ra->retired[i]);
    free(ra->retired);
}

void vm_destroy(VM *vm)
{
    if (!vm)
        return;
    ffi_drain_roots(vm);
#ifdef __APPLE__
    if (vm->space && keep_isolate_heap(vm))
        vm->space = NULL;
#endif
    if (vm->space) {
#ifdef _WIN32
        win_release(vm->space < vm->other ? vm->space : vm->other);
#else
        munmap(vm->space < vm->other ? vm->space : vm->other, HEAP_BYTES(vm->reserved_words));
#endif
    }
    free(vm->own.slots);
    for (size_t i = 0; i < vm->nlarge; i++)
        free(vm->large[i].object);
    free(vm->large);
    free(vm->handlers);
    free(vm->croots);
    for (size_t i = 0; i * FOREIGN_ROOT_CHUNK < vm->nforeign_roots; i++)
        free(vm->foreign_roots[i]);
    free(vm->foreign_roots);
    free(vm->trace_files);
    free(vm->files);
    free(vm->guards);
    Program *p = vm->program;
    if (p && p->owner == vm && isolates_free(p)) { /* or isolates still run it, an embedder's mistake */
#ifdef __APPLE__
        release_spare_heap(p);
#endif
        if (p->origins) {
            AddrMap *files = p->origins;
            for (size_t i = 0; i < files->cap; i++)
                if (files->keys[i])
                    free((void *)files->values[i]);
            addr_map_free(files);
            free(p->origins);
        }
        program_release(&p->space);
        free(p->published.slots);
        for (size_t i = 0; i < p->published.nretired; i++)
            free(p->published.retired[i]);
        free(p->published.retired);
        ra_free(&p->cells);
        ra_free(&p->consts);
        free(p->free_cells);
        free(p->free_globals);
        free(p->owned);
        free(p->free_consts);
        free(p->sealed_slot);
        free(p);
    }
#ifdef _WIN32
    win_release(vm);
#else
    munmap(vm, vm->block_bytes);
#endif
}

V *ra_at(RootArray *ra, size_t i)
{
    return &ra->chunks[i >> RA_CHUNK_BITS][i & (RA_CHUNK - 1)];
}

/* A full directory is replaced by one twice its size and kept: an isolate may be reading it
   (cell_function, or emitted code through the program), and it holds the same chunks. */
bool ra_push(RootArray *ra, V v, size_t *index)
{
    if (ra->count == ra->nchunks * RA_CHUNK) {
        if (ra->nchunks == ra->chunks_cap) {
            size_t cap = ra->chunks_cap ? 2 * ra->chunks_cap : 8;
            if (ra->chunks) { /* kept as soon as it moves, whatever fails next */
                V ***retired = realloc(ra->retired, (ra->nretired + 1) * sizeof *retired);
                if (!retired)
                    return false;
                ra->retired = retired;
            }
            V **chunks = malloc(cap * sizeof *chunks);
            if (!chunks)
                return false;
            if (ra->nchunks)
                memcpy(chunks, ra->chunks, ra->nchunks * sizeof *chunks);
            if (ra->chunks)
                ra->retired[ra->nretired++] = ra->chunks;
            __atomic_store_n(&ra->chunks, chunks, __ATOMIC_RELEASE);
            ra->chunks_cap = cap;
        }
        if (!(ra->chunks[ra->nchunks] = malloc(RA_CHUNK * sizeof(V))))
            return false;
        ra->nchunks++;
    }
    *index = ra->count++;
    *ra_at(ra, *index) = v;
    return true;
}

/* Weak lists: values that a collection drops when nothing else reaches
   them. */
static bool weak_push(V **list, size_t *n, size_t *cap, V v)
{
    V *l = grow_array(*list, cap, *n, sizeof *l, 16);
    if (!l)
        return false;
    *list = l;
    (*list)[(*n)++] = v;
    return true;
}

bool vm_track_file(VM *vm, V stream) { return weak_push(&vm->files, &vm->nfiles, &vm->files_cap, stream); }

bool vm_guard(VM *vm, V pointer, V value)
{
    Guard *guards = grow_array(vm->guards, &vm->guards_cap, vm->nguards, sizeof *guards, 16);
    if (!guards)
        return false;
    vm->guards = guards;
    vm->guards[vm->nguards++] = (Guard){pointer, value};
    return true;
}

/* Constant slots. A code object owns the range [cbase, cbase + nconst +
   ncode) of vm->program->consts: the collector copies those slots when it scans the
   code object, and once the code object is dead, clears them and reuses
   them. Its native code still holds their addresses, but cannot run again: a
   running function keeps its closure in its frame. Other slots are roots:
   sealed-call slots, which a load shares, and the ranges of code still being
   loaded. */
static bool add_free_consts(VM *vm, size_t start, size_t len)
{
    void *ranges = grow_array(vm->program->free_consts, &vm->program->free_consts_cap,
                              vm->program->nfree_consts, sizeof *vm->program->free_consts, 256);
    if (!ranges)
        return false; /* the slots are lost, nothing else */
    vm->program->free_consts = ranges;
    vm->program->free_consts[vm->program->nfree_consts].start = start;
    vm->program->free_consts[vm->program->nfree_consts++].len = len;
    return true;
}

/* n cleared slots for a code object being loaded, from the first free range
   that fits or else at the end; they are roots until vm_track_code. */
size_t vm_consts_alloc(VM *vm, size_t n, bool *ok)
{
    *ok = true;
    for (size_t i = 0; n && i < vm->program->nfree_consts; i++) {
        if (vm->program->free_consts[i].len < n)
            continue;
        size_t start = vm->program->free_consts[i].start;
        vm->program->free_consts[i].start += n;
        vm->program->free_consts[i].len -= n;
        if (!vm->program->free_consts[i].len)
            vm->program->free_consts[i] = vm->program->free_consts[--vm->program->nfree_consts];
        return start;
    }
    size_t start = vm->program->consts.count, slot;
    for (size_t i = 0; i < n && *ok; i++)
        *ok = ra_push(&vm->program->consts, V_CLEARED, &slot);
    return start;
}

/* Slots that code which could not be built took: cleared, so that what they held can go, and free. */
void vm_consts_release(VM *vm, size_t start, size_t n)
{
    for (size_t i = 0; i < n; i++)
        *ra_at(&vm->program->consts, start + i) = V_CLEARED;
    if (n)
        add_free_consts(vm, start, n);
}

/* A loaded code object takes over its range. If this fails, the slots stay
   roots, as before there was any of this. */
bool vm_track_code(VM *vm, V code)
{
    uint64_t *o = ptr(code);
    size_t base = o[CODE_CBASE], n = o[CODE_NCONST] + o[CODE_NCODE];
    if (!n || base + n > vm->program->consts.count)
        return n == 0;
    size_t had = vm->program->owned_cap;
    unsigned char *owned = grow_to(vm->program->owned, &vm->program->owned_cap, base + n, 1, 4096);
    if (!owned)
        return false;
    memset(owned + had, 0, vm->program->owned_cap - had);
    vm->program->owned = owned;
    memset(vm->program->owned + base, OWNED, n);
    return true;
}

static bool owned_slot(VM *vm, size_t i) { return i < vm->program->owned_cap && vm->program->owned[i]; }

/* Owned by code in the heap, whose collection copies them. */
static bool heap_slot(VM *vm, size_t i) { return owned_slot(vm, i) && vm->program->owned[i] != PROGRAM; }

/* After an image loads, whose code objects vm_track_code has taken: the
   runs of cleared slots that no code owns are the ranges freed before it was
   written. Sealed-call slots always hold a symbol or a procedure. */
void vm_find_free_consts(VM *vm)
{
    for (size_t i = 0; i < vm->program->consts.count;) {
        size_t j = i;
        while (j < vm->program->consts.count && !owned_slot(vm, j) && *ra_at(&vm->program->consts, j) == V_CLEARED)
            j++;
        if (j > i && !add_free_consts(vm, i, j - i))
            return;
        i = j > i ? j : i + 1;
    }
}

/* A run of permanent constants needs neither tracing nor sweeping.
   Read eight ownership bytes at once, even at an unaligned offset. */
static size_t skip_permanent(const Program *p, size_t i, size_t end)
{
    uint64_t tags;
    while (end - i >= sizeof tags) {
        memcpy(&tags, p->owned + i, sizeof tags);
        if (tags != PROGRAM * UINT64_C(0x0101010101010101))
            break;
        i += sizeof tags;
    }
    return i;
}

static int by_start(const void *a, const void *b)
{
    size_t x = *(const size_t *)a, y = *(const size_t *)b;
    return (x > y) - (x < y);
}

/* The owned slots of code objects the collection did not reach: cleared,
   then free, with neighbours merged. One pass in slot order, since a dead
   code object's range is just owned slots left unreached. */
static void sweep_code(VM *vm)
{
    size_t freed = 0, n = vm->program->owned_cap < vm->program->consts.count ? vm->program->owned_cap : vm->program->consts.count;
    for (size_t i = 0; i < n;) {
        i = skip_permanent(vm->program, i, n);
        if (i == n)
            break;
        if (vm->program->owned[i] != OWNED) {
            if (vm->program->owned[i] == REACHED)
                vm->program->owned[i] = OWNED;
            i++;
            continue;
        }
        size_t j = i;
        for (; j < n && vm->program->owned[j] == OWNED; j++) {
            vm->program->owned[j] = 0;
            *ra_at(&vm->program->consts, j) = V_CLEARED;
        }
        freed += add_free_consts(vm, i, j - i);
        i = j;
    }
    if (!freed)
        return;
    qsort(vm->program->free_consts, vm->program->nfree_consts, sizeof *vm->program->free_consts, by_start);
    size_t m = 0;
    for (size_t i = 0; i < vm->program->nfree_consts; i++) {
        if (m && vm->program->free_consts[m - 1].start + vm->program->free_consts[m - 1].len == vm->program->free_consts[i].start)
            vm->program->free_consts[m - 1].len += vm->program->free_consts[i].len;
        else
            vm->program->free_consts[m++] = vm->program->free_consts[i];
    }
    /* Keep the chunks for reuse, but stop scanning and saving a free tail. */
    if (m && vm->program->free_consts[m - 1].start + vm->program->free_consts[m - 1].len == vm->program->consts.count)
        vm->program->consts.count = vm->program->free_consts[--m].start;
    vm->program->nfree_consts = m;
}

/* Whether an address is in the heap's used part or in a live large object. */
bool vm_in_heap(const VM *vm, const void *at)
{
    const uint64_t *p = at;
    if ((p >= vm->space && p < vm->live_end) || (p >= vm->area_from && p < vm->hp))
        return true;
    size_t lo = 0, hi = vm->nlarge; /* the first large object after p */
    while (lo < hi) {
        size_t mid = lo + (hi - lo) / 2;
        if (vm->large[mid].object <= p)
            lo = mid + 1;
        else
            hi = mid;
    }
    return lo > 0 && !vm->large[lo - 1].spare && p < vm->large[lo - 1].object + vm->large[lo - 1].words;
}

void vm_root(VM *vm, V *slot)
{
    V **roots = grow_array(vm->croots, &vm->croots_cap, vm->ncroots, sizeof *roots, 64);
    if (!roots)
        fatal("cannot grow the C root stack");
    vm->croots = roots;
    vm->croots[vm->ncroots++] = slot;
}

/* Collection. */

typedef struct {
    uint64_t *from;
    size_t from_words;
    uint64_t *next; /* to-space allocation cursor */
    VM *vm;
    size_t *pending; /* large objects reached and not scanned yet */
    size_t npending, pending_cap;
} Copy;

/* A pointer outside from-space is to a large object, which stays where it
   is: the first time a collection reaches one, it is marked to be scanned. */
static V reach_large(Copy *c, V v)
{
    VM *vm = c->vm;
    uint64_t *p = ptr(v);
    size_t lo = 0, hi = vm->nlarge;
    while (lo < hi) {
        size_t mid = (lo + hi) / 2;
        if (vm->large[mid].object < p)
            lo = mid + 1;
        else
            hi = mid;
    }
    if (lo == vm->nlarge || vm->large[lo].object != p || vm->large[lo].spare)
        fatal("collector found a pointer outside the heap");
    if (!vm->large[lo].reached) {
        vm->large[lo].reached = true;
        size_t *more = grow_array(c->pending, &c->pending_cap, c->npending, sizeof *more, 16);
        if (!more)
            fatal("cannot grow the large object list");
        c->pending = more;
        c->pending[c->npending++] = lo;
    }
    return v;
}

/* What is in the program space stays where it is, and is not scanned: nothing there points
   into the heap. A symbol that is not published is marked, so that the sweep keeps it. */
static V reach_program(VM *vm, V v)
{
    uint64_t *p = ptr(v);
    if (in_symbols(vm, p) && !((p[SYM_CELL] >> PUBLISHED_BIT) & 1) && vm->program->owner == vm)
        p[SYM_CELL] |= UINT64_C(1) << MARK_BIT;
    return v;
}

static V copy_value(Copy *c, V v)
{
    if (!is_ptr(v))
        return v;
    uint64_t *p = ptr(v);
    if (p < c->from || p >= c->from + c->from_words) {
        if (in_program(c->vm, p))
            return reach_program(c->vm, v);
        if (!c->vm->copy_large)
            return reach_large(c, v);
    }
    if (p[0] == V_FORWARD)
        return p[1];
    /* Every object has at least two words, and most are pairs: copy those
       two directly, since a call to memcpy per object costs more than the
       copy. */
    uint64_t *q = c->next;
    q[0] = p[0];
    q[1] = p[1];
    size_t n = tag3(v) == TAG_PAIR ? 2 : obj_words(p[0]);
    for (size_t i = 2; i < n; i++)
        q[i] = p[i];
    c->next += n;
    V moved = tagged(q, tag3(v));
    p[0] = V_FORWARD;
    p[1] = moved;
    /* A list's spine is copied at once, so that it stays contiguous: a
       breadth-first copy scatters its pairs among everything else live, and
       walking it then misses the cache at every pair. Link each new pair to
       its predecessor here, while both copies are hot. */
    for (V t = q[1]; tag3(v) == TAG_PAIR && tag3(t) == TAG_PAIR;) {
        uint64_t *tp = ptr(t);
        if (tp < c->from || tp >= c->from + c->from_words || tp[0] == V_FORWARD)
            break;
        uint64_t *tq = c->next;
        tq[0] = tp[0];
        tq[1] = tp[1];
        c->next += 2;
        tp[0] = V_FORWARD;
        tp[1] = tagged(tq, TAG_PAIR);
        tq[-1] = tp[1]; /* tail of the preceding pair */
        t = tq[1];
    }
    return moved;
}

static void copy_slot(Copy *c, V *slot) { *slot = copy_value(c, *slot); }

/* Scan to-space linearly. A word at an object boundary is either a header or
   the head of a pair (docs/semantics.md, section 2). Many slots hold no pointer
   (fixnums, booleans, []), so they are tested before the call. A slot that
   holds the same pointer as the object's last one gets the same copy without
   the call: absvector fills every slot with the symbol shen.fail!, and a
   Prolog vector has a million of them. */
static void scan_values(Copy *c, uint64_t *s, uint64_t w)
{
    size_t first, count;
    obj_values(w, &first, &count);
    V last = 0, moved = 0;
    for (size_t i = 0; i < count; i++) {
        V v = s[first + i];
        if (v == last)
            s[first + i] = moved;
        else if (is_ptr(v))
            s[first + i] = moved = copy_value(c, last = v);
    }
}

static void scan(Copy *c, uint64_t *s)
{
    while (s < c->next) {
        uint64_t w = *s;
        if (is_header(w)) {
            scan_values(c, s, w);
            /* A code object's constant slots go with it, when it owns them. */
            if (hdr_type(w) == T_CODE && heap_slot(c->vm, s[CODE_CBASE]))
                for (size_t i = 0; i < s[CODE_NCONST] + s[CODE_NCODE]; i++) {
                    V *slot = ra_at(&c->vm->program->consts, s[CODE_CBASE] + i);
                    c->vm->program->owned[s[CODE_CBASE] + i] = REACHED;
                    if (is_ptr(*slot))
                        copy_slot(c, slot);
                }
            s += obj_words(w);
        } else {
            if (is_ptr(s[0]))
                copy_slot(c, &s[0]);
            /* Only an already linked tail can point to the next pair in
               to-space. Shared tails, cycles and dotted ends still need forwarding. */
            if (is_ptr(s[1]) && s[1] != tagged(s + 2, TAG_PAIR))
                copy_slot(c, &s[1]);
            s += 2;
        }
    }
}

/* Scan to-space from s, and the large objects reached, until neither has
   anything left to scan. */
static void drain(Copy *c, uint64_t *s)
{
    for (;;) {
        scan(c, s);
        s = c->next;
        if (!c->npending)
            return;
        uint64_t *o = c->vm->large[c->pending[--c->npending]].object;
        scan_values(c, o, o[0]);
    }
}

/* Only live blocks influence growth. Strings and byte buffers have no pointers to scan. */
typedef struct {
    size_t words, raw_words;
} LargeLive;

/* Dead large objects become spares, and the spares from the last collection
   go back to the system. */
static LargeLive sweep_large(VM *vm)
{
    LargeLive live = {0};
    size_t kept = 0;
    vm->large_words = 0;
    for (size_t i = 0; i < vm->nlarge; i++) {
        Large l = vm->large[i];
        if (l.spare) {
            free(l.object);
            continue;
        }
        if (l.reached) {
            live.words += l.words;
            unsigned type = hdr_type(l.object[0]);
            if (type == T_STRING || type == T_BYTES)
                live.raw_words += l.words;
        }
        l.spare = !l.reached;
        l.reached = false;
        vm->large[kept++] = l;
        vm->large_words += l.words;
    }
    vm->nlarge = kept;
    vm->large_since = 0;
    return live;
}

static void free_spares(VM *vm)
{
    size_t kept = 0;
    for (size_t i = 0; i < vm->nlarge; i++)
        if (vm->large[i].spare) {
            free(vm->large[i].object);
            vm->large_words -= vm->large[i].words;
        } else {
            vm->large[kept++] = vm->large[i];
        }
    vm->nlarge = kept;
}

static bool push_free(size_t **list, size_t *n, size_t *cap, size_t value)
{
    size_t *l = grow_array(*list, cap, *n, sizeof *l, 1024);
    if (!l)
        return false;
    *list = l;
    (*list)[(*n)++] = value;
    return true;
}

/* Free numbers at or above top leave the list. */
static void trim_free(size_t *list, size_t *n, size_t top)
{
    size_t kept = 0;
    for (size_t i = 0; i < *n; i++)
        if (list[i] < top)
            list[kept++] = list[i];
    *n = kept;
}

/* The table of symbols that are not published is weak (objects.c): after everything else is
   copied, a new table gets the symbols that were reached, as marked, or that symbol_needed
   keeps, with their names; the others give back their cells, global numbers and slots.
   Symbols published since the last collection leave the table. */
static void sweep_symbols(VM *vm, Copy *c)
{
    SymbolTable *old = &vm->own;
    size_t live = 0;
    for (size_t i = 0; i < old->cap; i++) {
        V s = old->slots[i];
        if (s && !symbol_published(s) && ((ptr(s)[SYM_CELL] >> MARK_BIT) & 1 || symbol_needed(vm, s)))
            live++;
    }
    size_t m = old->cap;
    while (m > 1024 && 4 * live < m)
        m /= 2;
    V *slots = calloc(m ? m : 1, sizeof *slots);
    if (!slots)
        return; /* everything stays until a collection has room */
    SymbolTable t = {slots, m, 0, false, NULL, 0};
    /* Cell 0 is none's, kept once it is made. */
    size_t top = vm->program->published_top > 1 ? vm->program->published_top : vm->program->cells.count ? 1 : 0;
    size_t global_top = vm->program->published_global_top > 1 ? vm->program->published_global_top : 1;
    uint64_t *mark = c->next;
    for (size_t i = 0; i < old->cap; i++) {
        V s = old->slots[i];
        if (!s || symbol_published(s))
            continue;
        uint64_t *p = ptr(s);
        if (!((p[SYM_CELL] >> MARK_BIT) & 1) && !symbol_needed(vm, s)) {
            size_t n = symbol_global(s);
            /* Kept, rather than lose its cell or number, if a list cannot grow. */
            if ((!n || push_free(&vm->program->free_globals, &vm->program->nfree_globals, &vm->program->free_globals_cap, n)) &&
                push_free(&vm->program->free_cells, &vm->program->nfree_cells, &vm->program->free_cells_cap, symbol_cell(s))) {
                if (n)
                    vm->globals[n] = V_CLEARED;
                program_clear_sealed_slot(vm->program, symbol_cell(s), false);
                program_free_symbol(vm, p);
                continue;
            }
            if (n)
                vm->program->nfree_globals--;
        }
        p[SYM_CELL] &= ~(UINT64_C(1) << MARK_BIT);
        if (symbol_cell(s) >= top)
            top = symbol_cell(s) + 1;
        if (symbol_global(s) >= global_top)
            global_top = symbol_global(s) + 1;
        copy_slot(c, &p[SYM_NAME]);
        symbol_table_put(&t, s);
    }
    /* Every cell in use has a symbol in a table, so those above the last one kept are free, and
       they leave the array: every collection walks it, and a burst of new symbols would
       otherwise slow them all for good. */
    trim_free(vm->program->free_cells, &vm->program->nfree_cells, top);
    vm->program->cells.count = 2 * top;
    trim_free(vm->program->free_globals, &vm->program->nfree_globals, global_top);
    vm->program->nglobals = global_top;
    drain(c, mark);
    free(old->slots);
    *old = t;
}


/* Slots above the published top are dead by the call-window invariants.
   Slots at or above the dirty mark hold fixnum 0 or V_CLEARED. After
   clearing up to the mark, we can lower it to FP + max_frame. Every
   suspended frame starts at or below FP, so none extends beyond that,
   and resumed callers write below it. Returns the new mark. */
static V *clear_above_top(const VM *vm, V *stack, size_t words, V *fp, V *top, V *limit)
{
    if (limit > top)
        fill_cleared(top, limit);
    V *mark = fp + vm->program->max_frame;
    if (mark > stack + words)
        mark = stack + words;
    return mark > top ? mark : top;
}

static LargeLive collect_into(VM *vm, uint64_t *to)
{
    uint64_t *from = vm->space < vm->area ? vm->space : vm->area;
    uint64_t *from_end = vm->space < vm->area ? vm->hp : vm->live_end;
    Copy c = {from, (size_t)(from_end - from), to, vm, NULL, 0, 0};
    for (V *p = vm->stack; p < vm->top; p++)
        copy_slot(&c, p);
    /* Function cells hold only what is in the program space (program_promote), and the constant
       slots of top-level code may point into its owner's heap alone, so only its collections
       scan them; another context's heap holds no code (Program). */
    bool owner = vm->program->owner == vm;
    for (size_t n = 1, top = __atomic_load_n(&vm->program->nglobals, __ATOMIC_ACQUIRE); n < top; n++)
        copy_slot(&c, &vm->globals[n]);
    ffi_drain_roots(vm);
    for (size_t i = 0; i < vm->nforeign_roots; i++)
        copy_slot(&c, &vm->foreign_roots[i / FOREIGN_ROOT_CHUNK][i % FOREIGN_ROOT_CHUNK].value);
    /* A slot of shared code may be bound by an isolate meanwhile (jit.c, resolving a call), so it is
       written only if what it holds moved, which a value of the program space never does. */
    size_t tracked = vm->program->owned_cap;
    if (tracked > vm->program->consts.count)
        tracked = vm->program->consts.count;
    for (size_t i = 0; owner && i < vm->program->consts.count; i++) {
        if (i < tracked)
            i = skip_permanent(vm->program, i, tracked);
        if (i == vm->program->consts.count)
            break;
        if (!owned_slot(vm, i)) {
            V *slot = ra_at(&vm->program->consts, i);
            V v = __atomic_load_n(slot, __ATOMIC_RELAXED), moved_to = copy_value(&c, v);
            if (moved_to != v)
                *slot = moved_to;
        }
    }
    for (size_t i = 0; i < vm->ncroots; i++)
        copy_slot(&c, vm->croots[i]);
    for (size_t i = 0; i < sizeof vm->args / sizeof vm->args[0]; i++)
        copy_slot(&c, &vm->args[i]);
    copy_slot(&c, &vm->exception);
    copy_slot(&c, &vm->fail);
    copy_slot(&c, &vm->chars);
    copy_slot(&c, &vm->messages);
    copy_slot(&c, &vm->trace);
    copy_slot(&c, &vm->dead);
    /* A guard's value counts as reached whether or not its pointer is, so what one pointer's
       value uses stays alive until that value has been taken. */
    for (size_t i = 0; i < vm->nguards; i++)
        copy_slot(&c, &vm->guards[i].value);
    drain(&c, to);
    /* The values of pointers that nothing reached go on the list. Each pair fits in the space
       its pointer, which is not copied, leaves in to-space, and holds only what is copied. */
    size_t guarded = 0;
    for (size_t i = 0; i < vm->nguards; i++) {
        uint64_t *o = ptr(vm->guards[i].pointer);
        if (o[0] == V_FORWARD) {
            vm->guards[guarded].pointer = o[1];
            vm->guards[guarded++].value = vm->guards[i].value;
        } else {
            uint64_t *pair = c.next;
            c.next += 2;
            pair[0] = vm->guards[i].value;
            pair[1] = vm->dead;
            vm->dead = tagged(pair, TAG_PAIR);
        }
    }
    vm->nguards = guarded;
    if (owner && !vm->program->isolates) /* once isolates exist, every symbol stays (objects.c) */
        sweep_symbols(vm, &c);
    free(c.pending);
    LargeLive large = sweep_large(vm);
    if (owner)
        sweep_code(vm);

    /* Sweep the file streams: keep those that were copied and are still
       open, and close those that nothing reached. */
    size_t kept = 0;
    for (size_t i = 0; i < vm->nfiles; i++) {
        uint64_t *o = ptr(vm->files[i]);
        if (o[0] != V_FORWARD) {
            if (o[STREAM_FLAGS] & STREAM_OPEN)
                fclose((FILE *)(uintptr_t)o[STREAM_HANDLE]);
        } else if (ptr(o[1])[STREAM_FLAGS] & STREAM_OPEN) {
            vm->files[kept++] = o[1];
        }
    }
    vm->nfiles = kept;
    if (owner && vm->program->sweep_native) {
        program_compile_lock(vm); /* an isolate may be compiling */
        vm->program->sweep_native(vm);
        program_compile_unlock(vm);
    }

    vm->space = to;
    vm->live_end = c.next;
    vm->collections++;
    vm_set_limit(vm, clear_above_top(vm, vm->stack, vm->stack_words, vm->fp, vm->top, vm->stack_limit));
    return large;
}

static double seconds(void)
{
    struct timespec t;
    clock_gettime(CLOCK_MONOTONIC, &t);
    return (double)t.tv_sec + (double)t.tv_nsec * 1e-9;
}

static bool collect(VM *vm, size_t need_words, uint64_t *fresh)
{
    double start = seconds();
    uint64_t *old = vm->space, *old_end = vm->live_end, *area_from = vm->area_from, *area_end = vm->hp;
    size_t held = (size_t)(old_end - old) + (size_t)(area_end - area_from) + vm->large_words;
    if (held > vm->peak_heap_words) {
        vm->peak_heap_words = held;
        vm->large_at_peak = vm->large_words;
    }
    LargeLive large = collect_into(vm, fresh ? fresh : vm->other);
    vm->other = old;
#ifdef __APPLE__
    if (fresh) {
        vm->area = fresh + vm->reserved_words + STAGGER_WORDS;
        vm->other = vm->area + vm->reserved_words + STAGGER_WORDS;
    }
#endif
    vm_fresh_area(vm);
    /* Under stress nothing is left to read where objects were, so that a stale pointer
       fails at once instead of finding what it pointed to still there. Not an address
       on any target, and tagged as a procedure if it is ever read as a value. */
    if (vm->stress) {
        for (uint64_t *p = old; p < old_end; p++)
            *p = UINT64_C(0xDEADDEADDEADDEAD);
        for (uint64_t *p = area_from; p < area_end; p++)
            *p = UINT64_C(0xDEADDEADDEADDEAD);
    }

    /* Large strings and buffers need no copying. Allow two words per
       word beyond twice the rest, then five quarters beyond eight times
       the rest. Even an all-buffer heap leaves room for the error reserve.
       Pending allocations and live vectors get the full growth factor. */
    size_t live = (size_t)(vm->live_end - vm->space) + large.words;
    size_t other = live + need_words - large.raw_words;
    size_t excess = large.raw_words > 2 * other ? large.raw_words - 2 * other : 0;
    size_t want = vm_semispace_for(live + need_words - excess) + 2 * excess;
    if (large.raw_words > 8 * other)
        want -= (large.raw_words - 8 * other) * 3 / 4;
    size_t limit = vm->max_words && vm->max_words < vm->reserved_words ? vm->max_words : vm->reserved_words;
    if (want > limit)
        want = limit;
    if (want > vm->space_words)
        grow_heap(vm, want);
    /* At SHEN_JIT_MAX_HEAP, the last tenth of the heap is a reserve: an
       allocation that does not fit below it fails, and raising the "out of
       memory" error may then use it. Without it, a heap full of live data
       would leave no room for the error. Large objects count, as in
       past_limit, though they take no room in the semispace. */
    if (vm->max_words) {
        size_t usable = vm->max_words / 10 * 9, space = vm->space_words - (size_t)(vm->live_end - vm->space);
        if (usable - (live < usable ? live : usable) < space)
            area_limit(vm, live < usable ? usable - live : 0);
    }
#ifdef _WIN32
    extend_area(vm, need_words);
    if (vm->stress)
        vm->deferred_words = 0; /* the next slow path must collect */
#endif
    /* Under stress, new objects go past the words just overwritten for as long as
       they fit, or they would land on what a stale pointer points to and hide it.
       And leave room for this request or vm->stress words, so inline allocation in
       native code also collects. */
    size_t room = need_words > vm->stress ? need_words : vm->stress;
    if (vm->stress) {
        if (room <= (size_t)(vm->hlimit - vm->area) &&
            (size_t)(area_end - vm->area) <= (size_t)(vm->hlimit - vm->area) - room)
            vm->hp = vm->area_from = area_end;
        if ((size_t)(vm->hlimit - vm->hp) >= room)
            vm->hlimit = vm->hp + room;
    }
    double pause = seconds() - start;
    vm->gc_seconds += pause;
    if (pause > vm->gc_longest)
        vm->gc_longest = pause;
    if ((size_t)(vm->hlimit - vm->hp) < need_words) {
        vm_fresh_area(vm); /* the reserve, for the error */
        return false;
    }
    return true;
}

bool vm_collect(VM *vm, size_t need_words)
{
    return collect(vm, need_words, NULL);
}

/* Round the start up, including when the reservation is only page
   aligned. Leave the address range in place for the next burst. */
static bool discard_tail(uint64_t *base, size_t keep, size_t words)
{
    uintptr_t from = page_round((uintptr_t)(base + keep));
    uintptr_t end = (uintptr_t)(base + words);
    if (from >= end)
        return true;
#ifdef _WIN32
    return win_decommit((void *)from, end - from);
#elif defined(__APPLE__)
    /* MADV_DONTNEED on macOS leaves the pages resident. */
    return mmap((void *)from, end - from, PROT_READ | PROT_WRITE,
                MAP_PRIVATE | MAP_ANON | MAP_FIXED, -1, 0) != MAP_FAILED;
#else
    return madvise((void *)from, end - from, MADV_DONTNEED) == 0;
#endif
}

#define STACK_MARGIN 1024

/* The post-collection dirty mark covers suspended frames. Leave room
   for unchecked leaf calls, and keep the main stack's initial 512 KiB. */
static bool trim_stack(VM *vm)
{
    size_t mark = (size_t)(vm->stack_limit - vm->stack);
    size_t want = vm->stack_words;
    while (want / 2 >= (1 << 16) && want / 2 >= mark + STACK_MARGIN)
        want /= 2;
    if (want == vm->stack_words)
        return true;
    if (!discard_tail(vm->stack, want, vm->stack_words)) {
#ifdef __APPLE__
        /* A failed fixed mapping may have removed part of the tail: give
           up all of it, holes included, so that vm_destroy unmaps the rest. */
        uintptr_t from = page_round((uintptr_t)(vm->stack + want)), end = (uintptr_t)vm + vm->block_bytes;
        if (from < end && munmap((void *)from, end - from) == 0)
            vm->block_bytes = from - (uintptr_t)vm;
        vm->stack_words = vm->stack_max_words = want;
#endif
        return false;
    }
    vm->stack_words = want;
    return true;
}

bool vm_trim_heap(VM *vm)
{
    /* Even the new to-space can hold poison from the previous collection. */
    uint64_t *fresh = NULL;
#ifdef __APPLE__
    if (vm_is_builder(vm))
        release_spare_heap(vm->program);
    /* MADV_DONTNEED leaves pages resident. Collect into a fresh reservation
       so a failed mapping cannot punch a hole in any of the three regions. */
    uint64_t *base = vm->space < vm->other ? vm->space : vm->other;
    size_t reserved, remaining = HEAP_BYTES(vm->reserved_words);
    size_t bytes = vm->reserved_words * sizeof(V);
    if (!vm->stress)
        fresh = reserve_heap(vm->reserved_words, vm->reserved_words, &reserved);
    if (fresh) {
        uint64_t *area = fresh + reserved + STAGGER_WORDS;
        uint64_t *other = area + reserved + STAGGER_WORDS;
        if (!commit_regions(fresh, area, other, vm->space_words)) {
            munmap(fresh, HEAP_BYTES(reserved));
            fresh = NULL;
        } else if (page_round(bytes) == bytes && munmap(vm->other, bytes) == 0) {
            /* The unused copying space lies at one end of the old mapping.
               Release it before faulting in pages for the survivors; if
               that fails, it goes with the rest. */
            if (base == vm->other)
                base += vm->reserved_words;
            remaining -= bytes;
        }
    }
#endif
    collect(vm, 0, fresh);
    free_spares(vm);
    bool ok = trim_stack(vm);
    if (vm->stress)
        return ok;
#ifdef __APPLE__
    if (!fresh || munmap(base, remaining) != 0)
        return false;
    return ok;
#else
    size_t live = (size_t)(vm->live_end - vm->space);
    size_t words = vm->space_words;
    size_t keep = 0;
#ifdef _WIN32
    /* Lower all three limits before decommitting, so partial failure
       is safe. Keep at least the initial 1 MiB when available. */
    words = vm->committed_words;
    keep = live;
    if (keep < (1 << 17))
        keep = 1 << 17;
    keep = page_round(keep * sizeof(V)) / sizeof(V);
    if (keep >= words)
        return ok;
    vm->committed_words = keep;
    area_limit(vm, (size_t)(vm->hlimit - vm->area) + vm->deferred_words);
    live = keep;
#endif
    ok &= discard_tail(vm->other, keep, words);
    ok &= discard_tail(vm->area, keep, words);
    ok &= discard_tail(vm->space, live, words);
    return ok;
#endif
}

#ifdef _WIN32
/* A short writable prefix is not a collection threshold. If extending
   it fails, collect normally and try to satisfy the request with less. */
bool vm_make_room(VM *vm, size_t words)
{
    if (!vm->stress && extend_area(vm, words))
        return true;
    return vm_collect(vm, words);
}
#endif

uint64_t *vm_alloc(VM *vm, size_t words)
{
    if ((size_t)(vm->hlimit - vm->hp) < words ||
        (vm->stress && (size_t)(vm->hlimit - vm->hp) > vm->stress)) {
        if (!vm_make_room(vm, words))
            return NULL;
    }
    uint64_t *p = vm->hp;
    vm->hp += words;
    return p;
}

/* Whether this would take what the heap holds past SHEN_JIT_MAX_HEAP, less its reserve. What
   it holds and not what it has room for: semispaces never shrink, so one grown to the limit
   would refuse every large object from then on, with nothing live. */
static bool past_limit(VM *vm, size_t words)
{
    size_t held = (size_t)(vm->live_end - vm->space) + (size_t)(vm->hp - vm->area_from) + vm->large_words;
    return held + words > vm->max_words / 10 * 9;
}

/* With room in the list, kept in address order. */
static void large_insert(VM *vm, uint64_t *p, size_t words)
{
    size_t i = vm->nlarge++;
    for (; i > 0 && vm->large[i - 1].object > p; i--)
        vm->large[i] = vm->large[i - 1];
    vm->large[i] = (Large){p, words, false, false};
    vm->large_words += words;
}

/* A large object: a spare block of the same size if there is one, or a new
   one. Large allocations count toward the next collection, which frees the
   dead ones, and toward SHEN_JIT_MAX_HEAP. */
static uint64_t *alloc_large(VM *vm, size_t words)
{
    if (!vm_large_room(vm, words, 1))
        return NULL;
    vm->large_since += words;
    for (size_t i = 0; i < vm->nlarge; i++)
        if (vm->large[i].spare && vm->large[i].words == words) {
            vm->large[i].spare = false;
            return vm->large[i].object;
        }
    uint64_t *p = malloc(words * sizeof(uint64_t));
    if (!p)
        return NULL;
    large_insert(vm, p, words);
    return p;
}

/* Room for large objects of `words` in all and `n` more blocks, which may collect; false if the
   limit leaves none. Then alloc_large makes one, or vm_adopt_large takes blocks, collecting nothing. */
bool vm_large_room(VM *vm, size_t words, size_t n)
{
    if (vm->large_since + words > vm->space_words || vm->stress)
        vm_collect(vm, 0);
    if (vm->max_words && past_limit(vm, words)) {
        free_spares(vm);
        if (past_limit(vm, words)) {
            vm_collect(vm, 0);
            free_spares(vm);
            if (past_limit(vm, words))
                return false;
        }
    }
    Large *more = grow_to(vm->large, &vm->large_cap, vm->nlarge + n, sizeof *more, 16);
    if (!more)
        return false;
    vm->large = more;
    return true;
}

static void charge_large(VM *vm, size_t words)
{
#ifdef _WIN32
    size_t deferred = words < vm->deferred_words ? words : vm->deferred_words;
    vm->deferred_words -= deferred;
    words -= deferred;
#endif
    size_t room = (size_t)(vm->hlimit - vm->hp);
    vm->hlimit -= words < room ? words : room;
}

/* A block malloc'd elsewhere, holding one object, becomes a large object of this heap: a message's,
   which its fragment kept alone (isolate.c), taken rather than copied. */
void vm_adopt_large(VM *vm, uint64_t *p, size_t words)
{
    vm->large_since += words;
    large_insert(vm, p, words);
    if (vm->max_words)
        charge_large(vm, words);
}

uint64_t *vm_alloc_object(VM *vm, size_t words)
{
    if (words < LARGE_WORDS)
        return vm_alloc(vm, words);
    uint64_t *p = alloc_large(vm, words);
    /* At SHEN_JIT_MAX_HEAP, the area's room is what the limit left at the last collection, and
       a large object takes its words from it: the limit is on small and large objects together. */
    if (p && vm->max_words)
        charge_large(vm, words);
    return p;
}

/* The live heap by object type, for SHEN_JIT_STATS: count[0] and words[0] are
   pairs, count[T] and words[T] objects of type T, after a collection. */
void vm_census(VM *vm, size_t count[T_LIMIT], size_t words[T_LIMIT])
{
    vm_collect(vm, 0);
    for (size_t i = 0; i < vm->nlarge; i++)
        if (!vm->large[i].spare) {
            count[hdr_type(vm->large[i].object[0])]++;
            words[hdr_type(vm->large[i].object[0])] += vm->large[i].words;
        }
    for (uint64_t *s = vm->space; s < vm->live_end;) {
        unsigned t = is_header(*s) ? hdr_type(*s) : 0;
        size_t n = t ? obj_words(*s) : 2;
        count[t]++;
        words[t] += n;
        s += n;
    }
}

/* Makes the first need_words slots usable by frames: grows the stack if it
   must, and raises the dirty mark, with a margin so that deepening recursion
   reaches the growth stub only now and then. Slots above the mark hold
   fixnum 0 or V_CLEARED, so raising it needs no clearing. */
bool vm_stack_reserve(VM *vm, size_t need_words)
{
    if (need_words > vm->stack_words && !vm_stack_grow(vm, need_words))
        return false;
    size_t mark = need_words + STACK_MARGIN;
    if (mark > vm->stack_words)
        mark = vm->stack_words;
    if (vm->stack + mark > vm->stack_limit)
        vm_set_limit(vm, vm->stack + mark);
    return true;
}

/* Sets the dirty mark, and the limit compiled code checks, which stays NULL
   while an interrupt is pending. The signal handler sets interrupted before
   clearing check_limit, so testing it after the store loses no interrupt. */
void vm_set_limit(VM *vm, V *mark)
{
    vm->stack_limit = mark;
    vm->check_limit = mark;
    if (vm->interrupted)
        vm->check_limit = NULL;
}
