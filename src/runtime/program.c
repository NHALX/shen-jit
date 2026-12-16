/* The program space (vm.h): a range of reserved address space, committed as it fills, that
   collections neither copy nor scan. Its start holds every symbol, in slots of SYM_WORDS that
   never move; a collection frees those of symbols that are not published and that nothing
   needs (heap.c). After them come the installed definitions: a definition is copied here when
   it is installed, with everything it reaches, and stays for good. So a collection stops
   copying the program, and none of it ever points into the heap. */
#define _DEFAULT_SOURCE /* MAP_ANON under -std=c11 with glibc */
#include "vm.h"

#include <assert.h>
#include <stdlib.h>
#include <string.h>
#ifndef _WIN32
#include <sys/mman.h>
#endif

#define PROGRAM_BYTES ((size_t)8 << 30) /* reserved: an eighth for symbols, the rest for objects */
#define LEAST_BYTES ((size_t)64 << 20)
#define COMMIT_WORDS ((size_t)1 << 17) /* 1 MiB at a time */

static void *reserve(size_t bytes)
{
#ifdef _WIN32
    return win_reserve(bytes);
#else
    void *p = mmap(NULL, bytes, PROT_NONE, MAP_PRIVATE | MAP_ANON, -1, 0);
    return p == MAP_FAILED ? NULL : p;
#endif
}

static bool commit(uint64_t *at, size_t words)
{
#ifdef _WIN32
    return win_commit(at, words * sizeof(uint64_t));
#else
    return mprotect(at, words * sizeof(uint64_t), PROT_READ | PROT_WRITE) == 0;
#endif
}

bool program_init(Space *p)
{
    memset(p, 0, sizeof *p);
    for (size_t bytes = PROGRAM_BYTES; bytes >= LEAST_BYTES; bytes /= 2)
        if ((p->base = reserve(bytes))) {
            p->bytes = bytes;
            p->objects = p->base + bytes / 8 / sizeof(uint64_t);
            p->end = p->base + bytes / sizeof(uint64_t);
            p->symbols_next = p->symbols_committed = p->base;
            p->objects_next = p->objects_committed = p->objects;
            return true;
        }
    return false;
}

void program_release(Space *p)
{
    if (!p->base)
        return;
#ifdef _WIN32
    win_release(p->base);
#else
    munmap(p->base, p->bytes);
#endif
    p->base = NULL;
    p->bytes = 0;
}

/* Commits up to `want`, which must lie before `limit`, in whole chunks where it can. */
static bool commit_to(uint64_t **committed, uint64_t *want, uint64_t *limit)
{
    if (want <= *committed)
        return true;
    if (want > limit)
        return false;
    size_t words = (size_t)(want - *committed);
    words = (words + COMMIT_WORDS - 1) / COMMIT_WORDS * COMMIT_WORDS;
    if (words > (size_t)(limit - *committed))
        words = (size_t)(limit - *committed);
    if (!commit(*committed, words))
        return false;
    *committed += words;
    return true;
}

uint64_t *program_alloc(VM *vm, size_t words)
{
    Space *p = &vm->program->space;
    if (words > (size_t)(p->end - p->objects_next) ||
        !commit_to(&p->objects_committed, p->objects_next + words, p->end))
        return NULL;
    uint64_t *at = p->objects_next;
    p->objects_next += words;
    return at;
}

/* Gives back what the last program_alloc took, before anything was written there, as a step after
   it failed: a save and the REPL's walk read every word of the space, and zeros taken for an odd
   number of words would be read as pairs, out of step with what follows. */
void program_unalloc(VM *vm, uint64_t *at, size_t words)
{
    Space *p = &vm->program->space;
    if (at + words == p->objects_next)
        p->objects_next = at;
}

/* A free slot holds 0, then the next free slot's index plus one. */
uint64_t *program_symbol_slot(VM *vm)
{
    Space *p = &vm->program->space;
    if (p->free_symbol) {
        uint64_t *slot = p->base + (p->free_symbol - 1) * SYM_WORDS;
        p->free_symbol = (size_t)slot[1];
        return slot;
    }
    if (SYM_WORDS > (size_t)(p->objects - p->symbols_next) ||
        !commit_to(&p->symbols_committed, p->symbols_next + SYM_WORDS, p->objects))
        return NULL;
    uint64_t *slot = p->symbols_next;
    p->symbols_next += SYM_WORDS;
    return slot;
}

void program_free_symbol(VM *vm, uint64_t *slot)
{
    Space *p = &vm->program->space;
    slot[0] = 0;
    slot[1] = p->free_symbol;
    slot[2] = slot[3] = 0;
    p->free_symbol = (size_t)(slot - p->base) / SYM_WORDS + 1;
}

/* For an image: room for what it holds, used. */
bool program_reserve(VM *vm, size_t symbol_words, size_t object_words)
{
    Space *p = &vm->program->space;
    if (!commit_to(&p->symbols_committed, p->base + symbol_words, p->objects) ||
        !commit_to(&p->objects_committed, p->objects + object_words, p->end))
        return false;
    p->symbols_next = p->base + symbol_words;
    p->objects_next = p->objects + object_words;
    return true;
}

/* A published symbol is never dropped, so its name moves here, where nothing points into
   the heap. */
bool program_publish(VM *vm, V sym)
{
    uint64_t *s = ptr(sym);
    if (symbol_published(sym))
        return true;
    V name = program_copy_string(vm, s[SYM_NAME]);
    if (name == V_CLEARED)
        return false;
    s[SYM_NAME] = name;
    if (!symbol_table_put(&vm->program->published, sym))
        return false;
    s[SYM_CELL] = (s[SYM_CELL] & ~(UINT64_C(1) << MARK_BIT)) | UINT64_C(1) << PUBLISHED_BIT;
    if (symbol_cell(sym) >= vm->program->published_top)
        vm->program->published_top = symbol_cell(sym) + 1;
    if (symbol_global(sym) >= vm->program->published_global_top)
        vm->program->published_global_top = symbol_global(sym) + 1;
    return true;
}

/* At the first spawn, the builder's own symbols are published, with their names, and from then
   on the published table is shared (objects.c): no symbol is freed again. */
bool program_publish_all(VM *vm)
{
    SymbolTable own = vm->own;
    bool ok = true;
    for (size_t i = 0; ok && i < own.cap; i++)
        if (own.slots[i] && !symbol_published(own.slots[i]))
            ok = program_publish(vm, own.slots[i]);
    if (!ok)
        return false;
    free(own.slots);
    vm->own = (SymbolTable){NULL, 0, 0, false, NULL, 0};
    vm->program->published.shared = true;
    return true;
}

/* From an address to its copy or offset. Promotion uses tagged addresses
   as keys to retain the source types. The hash ignores the tag bits. */
static size_t addr_map_index(const AddrMap *m, uintptr_t key)
{
    return (size_t)((key >> 3) * UINT64_C(0x9E3779B97F4A7C15) >> 20) & (m->cap - 1);
}

V addr_map_get(const AddrMap *m, uintptr_t key)
{
    if (!m->cap)
        return 0;
    for (size_t i = addr_map_index(m, key);; i = (i + 1) & (m->cap - 1)) {
        if (!m->keys[i])
            return 0;
        if (m->keys[i] == key)
            return m->values[i];
    }
}

bool addr_map_put(AddrMap *m, uintptr_t key, V value)
{
    if (!m->cap) {
        memset(m->small_keys, 0, sizeof m->small_keys);
        m->keys = m->small_keys;
        m->values = m->small_values;
        m->cap = ADDR_MAP_SMALL;
    } else if (m->n >= (m->cap == ADDR_MAP_SMALL ? 3 * m->cap / 4 : m->cap / 2)) {
        /* A new leaf with an inline body and its unpublished name can take
           nine entries. Let the small table fill further before allocating. */
        size_t cap = m->cap >= 32 ? 2 * m->cap : 64;
        uintptr_t *keys = calloc(cap, sizeof(uintptr_t));
        V *values = malloc(cap * sizeof(V));
        if (!keys || !values) {
            free(keys);
            free(values);
            return false;
        }
        size_t old_cap = m->cap;
        uintptr_t *old_keys = m->keys;
        V *old_values = m->values;
        m->keys = keys;
        m->values = values;
        m->cap = cap;
        m->n = 0;
        for (size_t i = 0; i < old_cap; i++)
            if (old_keys[i]) {
                size_t j = addr_map_index(m, old_keys[i]);
                while (m->keys[j])
                    j = (j + 1) & (cap - 1);
                m->keys[j] = old_keys[i];
                m->values[j] = old_values[i];
                m->n++;
            }
        if (old_keys != m->small_keys) {
            free(old_keys);
            free(old_values);
        }
    }
    size_t i = addr_map_index(m, key);
    while (m->keys[i])
        i = (i + 1) & (m->cap - 1);
    m->keys[i] = key;
    m->values[i] = value;
    m->n++;
    return true;
}

void addr_map_free(AddrMap *m)
{
    if (m->keys != m->small_keys) {
        free(m->keys);
        free(m->values);
    }
    m->keys = NULL;
    m->values = NULL;
    m->cap = m->n = 0;
}

/* Plan the entire graph before publishing a symbol or changing a constant slot.
   Nothing here allocates on the Shen heap, so every source address stays valid.
   The map holds word offsets plus one (zero means absent). Symbols already have
   addresses, but those still private must be published before taking the block. */
typedef struct {
    VM *vm;
    AddrMap offsets;
    size_t words, cap;
    V *items;
    V *small;
    bool invalid;
} Plan;

static size_t object_words(V v)
{
    return is_pair(v) ? 2 : obj_words(ptr(v)[0]);
}

static bool plan_object(Plan *p, V v)
{
    if (addr_map_get(&p->offsets, v))
        return true;
    size_t i = p->offsets.n, words = is_symbol(v) ? 0 : object_words(v);
    if (words > PROGRAM_BYTES / sizeof(V) - p->words || !addr_map_put(&p->offsets, v, p->words + 1))
        return false;
    if (i == p->cap) {
        V *more = malloc(2 * i * sizeof(V));
        if (!more)
            return false;
        memcpy(more, p->items, i * sizeof(V));
        if (p->items != p->small)
            free(p->items);
        p->items = more;
        p->cap *= 2;
    }
    p->items[i] = v;
    p->words += words;
    return true;
}

/* The loader's packed bytes are allowed only through CODE_BYTECODE.
   Check the edge before looking up the object, even for a repeated reference. */
static bool plan_value(Plan *p, V v)
{
    if (!is_ptr(v))
        return true;
    if (in_program(p->vm, ptr(v)))
        return !is_symbol(v) || symbol_published(v) || plan_object(p, v);
    if (is_pair(v) || is_type(v, T_STRING) || is_type(v, T_FLOAT) ||
        (is_proc(v) && hdr_type(ptr(v)[0]) == T_CLOSURE && !hdr_size(ptr(v)[0])) ||
        (is_type(v, T_CODE) && !ptr(v)[CODE_NATIVE] && is_type(ptr(v)[CODE_BYTECODE], T_BYTES)))
        return plan_object(p, v);
    p->invalid = true;
    return false;
}

static bool fresh_code(VM *vm, V v)
{
    /* A reinstalled leaf with permanent bytecode keeps its constant slots. */
    return is_type(v, T_CODE) && !in_program(vm, ptr(ptr(v)[CODE_BYTECODE]));
}

static bool plan_children(Plan *p, V v)
{
    V *s = ptr(v);
    if (is_pair(v))
        return plan_value(p, s[0]) && plan_value(p, s[1]);
    if (is_symbol(v))
        return true;
    if (is_type(v, T_CODE)) {
        if (!plan_value(p, s[CODE_NAME]) || !plan_value(p, s[CODE_INLINE]))
            return false;
        if (!fresh_code(p->vm, v))
            return true;
        if (!plan_object(p, s[CODE_BYTECODE]))
            return false;
        for (size_t i = 0; i < s[CODE_NCONST] + s[CODE_NCODE]; i++)
            if (!plan_value(p, *ra_at(&p->vm->program->consts, s[CODE_CBASE] + i)))
                return false;
        return true;
    }
    if (is_proc(v) && hdr_type(*s) == T_FOREIGN)
        return plan_object(p, s[FOREIGN_DESC]);
    size_t first, count;
    obj_values(*s, &first, &count);
    for (size_t i = 0; i < count; i++)
        if (!plan_value(p, s[first + i]))
            return false;
    return true;
}

static V relocate(Plan *p, V *base, V v)
{
    if (!is_ptr(v) || is_symbol(v))
        return v;
    size_t offset = addr_map_get(&p->offsets, v);
    if (!offset) {
        assert(in_program(p->vm, ptr(v)));
        return v;
    }
    return tagged(base + (offset - 1), tag3(v));
}

/* Every reference now has a destination. No allocation or failure from here
   through the transfer of constant slots to the program. */
static size_t materialize(Plan *p, V *base, V *dst, V v)
{
    V *s = ptr(v);
    if (is_pair(v)) {
        dst[0] = relocate(p, base, s[0]);
        dst[1] = relocate(p, base, s[1]);
        return 2;
    }
    size_t first, count, words = obj_words(*s);
    memcpy(dst, s, words * sizeof(V));
    obj_values(*s, &first, &count);
    for (size_t i = first; i < first + count; i++)
        dst[i] = relocate(p, base, s[i]);
    if (fresh_code(p->vm, v)) {
        Program *program = p->vm->program;
        size_t start = s[CODE_CBASE], n = s[CODE_NCONST] + s[CODE_NCODE];
        for (size_t i = 0; i < n; i++) {
            V *slot = ra_at(&program->consts, start + i);
            *slot = relocate(p, base, *slot);
        }
        if (n && start + n <= program->owned_cap)
            memset(program->owned + start, PROGRAM, n);
    }
    return words;
}

static V promote(Plan *p, V root, bool foreign)
{
    /* Only the FFI's own procedure and read-only descriptor vector get
       this exception. Their contents follow the usual rules. */
    if (!(foreign ? plan_object(p, root) : plan_value(p, root)))
        return V_CLEARED;
    for (size_t i = 0; i < p->offsets.n; i++)
        if (!plan_children(p, p->items[i]))
            return V_CLEARED;
    for (size_t i = 0; i < p->offsets.n; i++)
        if (is_symbol(p->items[i]) && !program_publish(p->vm, p->items[i]))
            return V_CLEARED;
    V *base = program_alloc(p->vm, p->words);
    if (!base)
        return V_CLEARED;
    V *dst = base;
    for (size_t i = 0; i < p->offsets.n; i++) {
        V v = p->items[i];
        if (!is_symbol(v))
            dst += materialize(p, base, dst, v);
    }
    assert(dst == base + p->words);
    return relocate(p, base, root);
}

static V promote_root(VM *vm, V root, bool foreign, const char **why)
{
    V small[ADDR_MAP_SMALL];
    Plan p = {.vm = vm, .cap = ADDR_MAP_SMALL, .items = small, .small = small};
    V copy = promote(&p, root, foreign);
    if (copy == V_CLEARED) {
        if (!p.invalid)
            *why = "out of memory";
        else if (foreign)
            *why = "~S: a foreign description may hold only symbols, numbers, strings and lists of them";
        else
            *why = "~S: code may hold only symbols, numbers, strings, booleans and lists of them";
    }
    if (p.items != p.small)
        free(p.items);
    addr_map_free(&p.offsets);
    return copy;
}

V program_promote_foreign(VM *vm, V proc, const char **why)
{
    return promote_root(vm, proc, true, why);
}

V program_promote(VM *vm, V closure, const char **why)
{
    return promote_root(vm, closure, false, why);
}

/* A definition gets a new permanent closure even when it reuses the
   previous code. Keep debug paths out of both the GC heap and the image. */
static void record_origin(VM *vm, V name, V proc)
{
    static const char marker[] = "shen-jit.module.*origin*";
    V sym = symbol_find(vm, marker, sizeof marker - 1);
    V pair = sym == V_NIL ? V_NIL : global_value(vm, sym);
    if (!is_pair(pair) || ptr(pair)[0] != name || !is_type(ptr(pair)[1], T_STRING))
        return;
    V file = ptr(pair)[1];
    size_t n = string_length(file);
    const char *path = string_bytes(file);
    if (!n || n > TRACE_PATH)
        return;
    for (size_t i = 0; i < n; i++)
        if ((unsigned char)path[i] < 32 || path[i] == 127)
            return;
    char *copy = malloc(n + 1);
    if (copy) {
        memcpy(copy, path, n);
        copy[n] = 0;
        if (!addr_map_put(vm->program->origins, (uintptr_t)ptr(proc), (V)copy))
            free(copy);
    }
}

/* Install a promoted procedure. Record a name the current module seals before
   publishing it, so a failed load can unseal it on retry. */
bool program_install(VM *vm, V name, V proc)
{
    if (vm->seal_user) {
        static const char defined[] = "shen-jit.module.*defined*";
        V log = symbol_find(vm, defined, sizeof defined - 1);
        V *slot = log == V_NIL ? NULL : global_slot(vm, log);
        if (slot && (*slot == V_NIL || is_pair(*slot))) {
            V entry = make_pair(vm, name, *slot);
            if (entry == V_CLEARED)
                return false;
            *slot = entry;
        }
    }
    if (!program_define(vm, symbol_cell(name), proc))
        return false;
    if (vm->program->origins)
        record_origin(vm, name, proc);
    if (vm->seal_user)
        symbol_seal(name);
    return true;
}

/* The function of the symbol with this cell is proc from now on, for the JIT and for sealed calls. */
bool program_define(VM *vm, size_t cell, V proc)
{
    if (vm->program->jit && !jit_redefine(vm, cell, proc))
        return false;
    *cell_function(vm, cell) = proc;
    program_clear_sealed_slot(vm->program, cell, true);
    return true;
}

/* A string in the program space, for a value every isolate reads, such as *version*; or
   V_CLEARED when there is no room. */
V program_copy_string(VM *vm, V string)
{
    if (in_program(vm, ptr(string)))
        return string;
    size_t words = obj_words(ptr(string)[0]);
    uint64_t *q = program_alloc(vm, words);
    if (!q)
        return V_CLEARED;
    memcpy(q, ptr(string), words * sizeof(uint64_t));
    return tagged(q, TAG_OBJECT);
}
