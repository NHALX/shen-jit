/* The program space (vm.h): a range of reserved address space, committed as it fills, that
   collections neither copy nor scan. Its start holds every symbol, in slots of SYM_WORDS that
   never move; a collection frees those of symbols that are not published and that nothing
   needs (heap.c). After them come the installed definitions: a definition is copied here when
   it is installed, with everything it reaches, and stays for good. So a collection stops
   copying the program, and none of it ever points into the heap. */
#include "vm.h"

#include <assert.h>
#include <stdlib.h>
#include <string.h>

#define PROGRAM_BYTES ((size_t)8 << 30) /* reserved: an eighth for symbols, the rest for objects */
#define LEAST_BYTES ((size_t)64 << 20)
#define COMMIT_WORDS ((size_t)1 << 17) /* 1 MiB at a time */

bool program_init(Space *p)
{
    memset(p, 0, sizeof *p);
    for (size_t bytes = PROGRAM_BYTES; bytes >= LEAST_BYTES; bytes /= 2)
        if ((p->base = reserve_pages(bytes))) {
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
    release_pages(p->base, p->bytes);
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
    if (!commit_pages(*committed, words * sizeof(V)))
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

/* A symbol's cell is its slot index plus one. The free list uses that
   same number, with zero reserved for the end. Function and arity stay
   together in one chunk, so only the first push can need allocation. */
uint64_t *program_symbol_slot(VM *vm)
{
    Space *p = &vm->program->space;
    if (p->free_symbol) {
        uint64_t *slot = p->base + (p->free_symbol - 1) * SYM_WORDS;
        slot[SYM_CELL] = p->free_symbol;
        p->free_symbol = slot[1];
        return slot;
    }
    if (SYM_WORDS > (size_t)(p->objects - p->symbols_next) ||
        !commit_to(&p->symbols_committed, p->symbols_next + SYM_WORDS, p->objects))
        return NULL;
    RootArray *cells = &vm->program->cells;
    size_t unused, end = cells->count ? cells->count + 2 : 4;
    while (cells->count < end)
        if (!ra_push(cells, V_CLEARED, &unused))
            return NULL;
    uint64_t *slot = p->symbols_next;
    p->symbols_next += SYM_WORDS;
    slot[SYM_CELL] = end / 2 - 1;
    return slot;
}

void program_free_symbol(VM *vm, uint64_t *slot)
{
    Space *p = &vm->program->space;
    slot[0] = 0;
    slot[1] = p->free_symbol;
    p->free_symbol = slot[SYM_CELL] & CELL_MASK;
    slot[2] = slot[3] = 0;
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

/* Entries stay in insertion order. Only their one-based indices move
   when the hash table grows. */
V addr_map_get(const AddrMap *m, uintptr_t key)
{
    for (size_t i = addr_map_index(m, key); m->slots[i]; i = (i + 1) & (m->cap - 1)) {
        const AddrEntry *e = &m->entries[m->slots[i] - 1];
        if (e->key == key)
            return e->value;
    }
    return 0;
}

static void index_entry(AddrMap *m, size_t n)
{
    size_t i = addr_map_index(m, m->entries[n].key);
    while (m->slots[i])
        i = (i + 1) & (m->cap - 1);
    m->slots[i] = n + 1;
}

bool addr_map_put(AddrMap *m, uintptr_t key, V value)
{
    if (m->n >= (m->cap == ADDR_MAP_SMALL ? ADDR_MAP_INLINE : m->cap / 2)) {
        size_t cap = m->cap == ADDR_MAP_SMALL ? 64 : 2 * m->cap;
        /* One block for the probe table and its half-capacity entries. */
        size_t *slots = calloc(cap / 2, 2 * sizeof *slots + sizeof(AddrEntry));
        if (!slots)
            return false;
        AddrEntry *entries = (AddrEntry *)(slots + cap);
        memcpy(entries, m->entries, m->n * sizeof *entries);
        if (m->slots != m->small_slots)
            free(m->slots);
        m->slots = slots;
        m->entries = entries;
        m->cap = cap;
        for (size_t i = 0; i < m->n; i++)
            index_entry(m, i);
    }
    m->entries[m->n] = (AddrEntry){key, value};
    index_entry(m, m->n);
    m->n++;
    return true;
}

void addr_map_free(AddrMap *m)
{
    if (m->slots != m->small_slots)
        free(m->slots);
}

/* Plan the entire graph before publishing a symbol or changing a constant slot.
   Nothing here allocates on the Shen heap, so every source address stays valid.
   The map holds word offsets plus one (zero means absent). Symbols already have
   addresses, but those still private must be published before taking the block. */
typedef struct {
    VM *vm;
    AddrMap *offsets;
    size_t words;
    bool invalid;
} Plan;

bool program_plan_object(AddrMap *offsets, size_t *total, V v)
{
    size_t words = is_symbol(v) ? 0 : object_words(v);
    if (words > PROGRAM_BYTES / sizeof(V) - *total || !addr_map_put(offsets, v, *total + 1))
        return false;
    *total += words;
    return true;
}

static bool plan_object(Plan *p, V v)
{
    if (addr_map_get(p->offsets, v))
        return true;
    return program_plan_object(p->offsets, &p->words, v);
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
    size_t offset = addr_map_get(p->offsets, v);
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
        vm_track_code(program, s, PROGRAM);
    }
    return words;
}

static V copy_plan(Plan *p, V root, bool shared)
{
    V *base = program_alloc(p->vm, p->words);
    if (!base)
        return V_CLEARED;
    V *dst = base;
    for (size_t i = 0; i < p->offsets->n; i++) {
        V v = p->offsets->entries[i].key;
        if (is_symbol(v))
            continue;
        size_t n = materialize(p, base, dst, v);
        if (shared && (is_type(v, T_VECTOR) || is_type(v, T_BYTES)))
            dst[0] |= SHARED_BIT;
        dst += n;
    }
    assert(dst == base + p->words);
    return relocate(p, base, root);
}

V program_share(VM *vm, AddrMap *offsets, size_t words, V root)
{
    /* Hold the symbol allocation lock until the block is whole. Saving
       an image and walking program space at the REPL take it too. */
    Plan plan = {.vm = vm, .offsets = offsets, .words = words};
    program_shared_lock();
    V copy = copy_plan(&plan, root, true);
    program_shared_unlock();
    return copy;
}

static V promote(Plan *p, V root, bool foreign)
{
    /* Only the FFI's own procedure and read-only descriptor vector get
       this exception. Their contents follow the usual rules. */
    if (!(foreign ? plan_object(p, root) : plan_value(p, root)))
        return V_CLEARED;
    for (size_t i = 0; i < p->offsets->n; i++)
        if (!plan_children(p, p->offsets->entries[i].key))
            return V_CLEARED;
    /* The map can no longer grow. Publish and copy in discovery order. */
    for (size_t i = 0; i < p->offsets->n; i++) {
        V v = p->offsets->entries[i].key;
        if (is_symbol(v) && !program_publish(p->vm, v))
            return V_CLEARED;
    }
    return copy_plan(p, root, false);
}

static V promote_root(VM *vm, V root, bool foreign, const char **why)
{
    AddrMap offsets = ADDR_MAP_INIT(offsets);
    Plan p = {.vm = vm, .offsets = &offsets};
    V copy = promote(&p, root, foreign);
    if (copy == V_CLEARED) {
        if (!p.invalid)
            *why = "out of memory";
        else if (foreign)
            *why = "~S: a foreign description may hold only symbols, numbers, strings and lists of them";
        else
            *why = "~S: code may hold only symbols, numbers, strings, booleans and lists of them";
    }
    addr_map_free(&offsets);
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
