/* Object constructors and the symbol table. Every constructor roots its value
   arguments while it allocates; a NULL allocation returns V_CLEARED, which no
   Shen value equals, so callers can raise "out of memory". */
#include "vm.h"

#include <pthread.h>

#include <string.h>

#define XXH_INLINE_ALL
#include "../../vendor/xxhash/xxhash.h"

#define FAILED V_CLEARED

V make_pair(VM *vm, V head, V tail)
{
    vm_root(vm, &head);
    vm_root(vm, &tail);
    uint64_t *p = vm_alloc(vm, 2);
    vm_unroot(vm, 2);
    if (!p)
        return FAILED;
    p[0] = head;
    p[1] = tail;
    return tagged(p, TAG_PAIR);
}

static V make_byte_object(VM *vm, unsigned type, const void *bytes, size_t len)
{
    if (len >= HEADER_SIZE_LIMIT)
        return FAILED;
    uint64_t h = HEADER(type, len);
    uint64_t *p = vm_alloc_object(vm, obj_words(h));
    if (!p)
        return FAILED;
    p[0] = h;
    p[obj_words(h) - 1] = 0; /* zero the padding of the last word */
    if (bytes && len)
        memcpy(p + 1, bytes, len);
    else if (len)
        memset(p + 1, 0, len);
    return tagged(p, TAG_OBJECT);
}

/* The bytes must not be inside the heap, since allocation can move them. */
V make_string(VM *vm, const char *bytes, size_t len)
{
    return make_byte_object(vm, T_STRING, bytes, len);
}

/* All zero when bytes is NULL. */
V make_bytes(VM *vm, const void *bytes, size_t len)
{
    return make_byte_object(vm, T_BYTES, bytes, len);
}

V make_float(VM *vm, double d)
{
    uint64_t *p = vm_alloc(vm, FLOAT_WORDS);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_FLOAT, 0);
    memcpy(p + FLOAT_VALUE, &d, sizeof d);
    return tagged(p, TAG_OBJECT);
}

V make_vector(VM *vm, size_t n, V fill)
{
    if (n >= HEADER_SIZE_LIMIT)
        return FAILED;
    uint64_t h = HEADER(T_VECTOR, n);
    vm_root(vm, &fill);
    uint64_t *p = vm_alloc_object(vm, obj_words(h));
    vm_unroot(vm, 1);
    if (!p)
        return FAILED;
    p[0] = h;
    p[1] = V_NIL; /* padding of an empty vector */
    for (size_t i = 0; i < n; i++)
        p[1 + i] = fill;
    return tagged(p, TAG_OBJECT);
}

/* The captures are read after allocating, so they must be rooted by the
   caller, normally in guest stack slots. */
V make_closure(VM *vm, V code, size_t ncaps, const V *caps)
{
    vm_root(vm, &code);
    uint64_t *p = vm_alloc(vm, CLO_CAPS + ncaps);
    vm_unroot(vm, 1);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_CLOSURE, ncaps);
    p[PROC_ENTRY] = (uint64_t)(uintptr_t)vm->program->compile_stub;
    p[CLO_CODE] = code;
    for (size_t i = 0; i < ncaps; i++)
        p[CLO_CAPS + i] = caps[i];
    return tagged(p, TAG_PROC);
}

V make_foreign(VM *vm, V desc, size_t arity)
{
    vm_root(vm, &desc);
    uint64_t *p = vm_alloc(vm, FOREIGN_WORDS);
    vm_unroot(vm, 1);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_FOREIGN, 0);
    p[PROC_ENTRY] = (uint64_t)(uintptr_t)vm->program->foreign_stub;
    p[FOREIGN_DESC] = desc;
    p[FOREIGN_ADDRESS] = 0; /* found on the first call */
    p[FOREIGN_ARITY] = arity;
    return tagged(p, TAG_PROC);
}

V make_pointer(VM *vm, uint64_t address, V kind)
{
    vm_root(vm, &kind);
    uint64_t *p = vm_alloc(vm, POINTER_WORDS);
    vm_unroot(vm, 1);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_POINTER, 0);
    p[POINTER_KIND] = kind;
    p[POINTER_OWNER] = V_NIL;
    p[POINTER_ADDRESS] = address;
    p[POINTER_LENGTH] = 0;
    return tagged(p, TAG_OBJECT);
}

V make_code(VM *vm, V name, V bytecode, size_t arity, size_t frame,
            size_t cbase, size_t nconst, size_t ncode, V inline_body)
{
    vm_root(vm, &name);
    vm_root(vm, &bytecode);
    vm_root(vm, &inline_body);
    uint64_t *p = vm_alloc(vm, CODE_WORDS);
    vm_unroot(vm, 3);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_CODE, 0);
    p[CODE_NATIVE] = 0;
    p[CODE_ARITY] = arity;
    p[CODE_FRAME] = frame;
    p[CODE_CBASE] = cbase;
    p[CODE_NCONST] = nconst;
    p[CODE_NCODE] = ncode;
    p[CODE_NAME] = name;
    p[CODE_BYTECODE] = bytecode;
    p[CODE_INLINE] = inline_body;
    return tagged(p, TAG_OBJECT);
}

/* value is V_CLEARED for none; see exception_message. */
V make_exception(VM *vm, V message, V value)
{
    vm_root(vm, &message);
    vm_root(vm, &value);
    uint64_t *p = vm_alloc(vm, EXC_WORDS);
    vm_unroot(vm, 2);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_EXCEPTION, 0);
    p[EXC_MESSAGE] = message;
    p[EXC_VALUE] = value;
    return tagged(p, TAG_OBJECT);
}

V make_stream(VM *vm, uint64_t flags, void *handle)
{
    uint64_t *p = vm_alloc(vm, STREAM_WORDS);
    if (!p)
        return FAILED;
    p[0] = HEADER(T_STREAM, 0);
    p[STREAM_FLAGS] = flags;
    p[STREAM_HANDLE] = (uint64_t)(uintptr_t)handle;
    return tagged(p, TAG_OBJECT);
}

/* Symbols. The hash is computed from the name once, so it never depends on an
   address. Every symbol has a slot of the program space, where it never moves
   (program.c), and is in one of two tables: the published ones, which stay,
   and the others, held weakly: a collection drops those that nothing else
   reaches and no binding or call needs (heap.c). */

uint64_t hash_bytes(const void *bytes, size_t len) { return XXH3_64bits(bytes, len); }

/* shen-jit.xxh64's: XXH64 with seed 0, which other programs and formats share. */
uint64_t hash_xxh64(const void *bytes, size_t len) { return XXH64(bytes, len, 0); }

/* The word at SYM_CELL holds the function cell's index, and the global's
   number above it. Above those (vm.h): the
   symbol's kind for shen-jit.symbol-kind (bits 56-57), whether the function
   it names is sealed (bit 58): calls to it may be bound once, and it cannot
   be redefined; whether compiled code calls it by name (bit 59), through its
   cell's index rather than the symbol; whether it is published (bit 60); and
   the collector's mark (bit 61). */
size_t symbol_cell(V sym) { return (size_t)(ptr(sym)[SYM_CELL] & CELL_MASK); }

bool symbol_sealed(V sym) { return (ptr(sym)[SYM_CELL] >> SEALED_BIT) & 1; }

void symbol_seal(V sym) { __atomic_fetch_or(&ptr(sym)[SYM_CELL], UINT64_C(1) << SEALED_BIT, __ATOMIC_RELAXED); }

void symbol_set_sealed_slot(V sym, size_t slot)
{
    __atomic_store_n(ptr(sym), HEADER(T_SYMBOL, slot + 1), __ATOMIC_RELAXED);
}

void symbol_unseal(V sym)
{
    __atomic_fetch_and(&ptr(sym)[SYM_CELL], ~(UINT64_C(1) << SEALED_BIT), __ATOMIC_RELAXED);
    symbol_set_sealed_slot(sym, SIZE_MAX);
}

void symbol_mark_called(V sym) { __atomic_fetch_or(&ptr(sym)[SYM_CELL], UINT64_C(1) << CALLED_BIT, __ATOMIC_RELAXED); }

/* The kind of a symbol named s: 0 if the kernel's symbol? rejects it, 1 for
   a symbol, 2 for a variable. The kernel accepts the names { } : ; , and
   names of its symbol characters that do not start with a digit; a variable
   starts with A-Z. */
static bool symbol_char(unsigned char ch)
{
    return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') || (ch >= '0' && ch <= '9') ||
           (ch && strchr("=-*/+_?$!@~.><&%'#`", ch));
}

static uint64_t name_kind(const unsigned char *s, size_t n)
{
    if (n == 1 && s[0] && strchr("{}:;,", s[0]))
        return 1;
    if (n == 0 || (s[0] >= '0' && s[0] <= '9'))
        return 0;
    for (size_t i = 0; i < n; i++)
        if (!symbol_char(s[i]))
            return 0;
    return s[0] >= 'A' && s[0] <= 'Z' ? 2 : 1;
}

/* Insert into reserved space. This release is the last step in publishing
   a symbol: a reader that finds it must see its permanent name and flags. */
void symbol_table_put(SymbolTable *t, V sym)
{
    size_t i = ptr(sym)[SYM_HASH] & (t->cap - 1);
    while (t->slots[i])
        i = (i + 1) & (t->cap - 1);
    __atomic_store_n(&t->slots[i], sym, __ATOMIC_RELEASE);
    t->count++;
}

/* Make room before changing a symbol or copying its name. A shared
   table keeps its old arrays for readers already probing them. */
bool symbol_table_reserve(SymbolTable *t, size_t count)
{
    if (2 * count <= t->cap)
        return true;
    size_t cap = t->cap ? t->cap : 1024;
    while (2 * count > cap)
        cap *= 2;
    if (t->shared) {
        V **retired = realloc(t->retired, (t->nretired + 1) * sizeof *retired);
        if (!retired)
            return false;
        t->retired = retired;
    }
    SymbolTable grown = {.slots = calloc(cap, sizeof(V)), .cap = cap};
    if (!grown.slots)
        return false;
    for (size_t i = 0; i < t->cap; i++)
        if (t->slots[i])
            symbol_table_put(&grown, t->slots[i]);
    if (t->shared)
        t->retired[t->nretired++] = t->slots;
    else
        free(t->slots);
    __atomic_store_n(&t->slots, grown.slots, __ATOMIC_RELEASE);
    __atomic_store_n(&t->cap, cap, __ATOMIC_RELEASE);
    return true;
}

/* The symbol of that name in the table, or 0: what the probe read, as the empty entry where it
   stopped may meanwhile take another name's symbol. Once isolates exist, the published table is
   read without a lock while another isolate adds to it: the capacity is read first, then the
   array, which a growth stores in the other order, and an entry is stored only once its symbol is
   whole. A reader that sees the new array with the old capacity may miss a symbol, which interning
   then finds under the lock. */
static V table_find(SymbolTable *t, uint64_t hash, const char *bytes, size_t len)
{
    size_t cap = __atomic_load_n(&t->cap, __ATOMIC_ACQUIRE);
    V *slots = __atomic_load_n(&t->slots, __ATOMIC_ACQUIRE);
    if (!cap)
        return 0;
    for (size_t i = hash & (cap - 1);; i = (i + 1) & (cap - 1)) {
        V s = __atomic_load_n(&slots[i], __ATOMIC_ACQUIRE);
        if (!s)
            return 0;
        V name = ptr(s)[SYM_NAME];
        if (ptr(s)[SYM_HASH] == hash && string_length(name) == len && memcmp(string_bytes(name), bytes, len) == 0)
            return s;
    }
}

/* The symbol of that name, published or not, or 0. */
static V find(VM *vm, uint64_t hash, const char *bytes, size_t len)
{
    V s = table_find(&vm->program->published, hash, bytes, len);
    return s ? s : table_find(&vm->own, hash, bytes, len);
}

/* Cell zero is reserved. Each other cell belongs to the symbol at the
   preceding zero-based slot, including after image compaction. */
V cell_symbol(VM *vm, size_t cell)
{
    if (!cell)
        return V_NIL;
    V *s = vm->program->space.base + (cell - 1) * SYM_WORDS;
    return __atomic_load_n(s, __ATOMIC_RELAXED) ? tagged(s, TAG_SYMBOL) : V_NIL;
}

/* New symbols and global numbers, once isolates exist: any isolate makes them. */
static pthread_mutex_t shared_lock = PTHREAD_MUTEX_INITIALIZER;

/* For a walk of the program space that must not meet an object half made (jit.c). */
void program_shared_lock(void) { pthread_mutex_lock(&shared_lock); }
void program_shared_unlock(void) { pthread_mutex_unlock(&shared_lock); }

/* For a lookup that makes nothing and must not miss: a miss while another isolate grows the
   published table is looked up again under the lock that growth takes. */
static V published_sure(VM *vm, V found, uint64_t hash, const char *bytes, size_t len)
{
    if (found || !vm->program->isolates)
        return found;
    pthread_mutex_lock(&shared_lock);
    found = table_find(&vm->program->published, hash, bytes, len);
    pthread_mutex_unlock(&shared_lock);
    return found;
}

V published_find(VM *vm, const char *bytes, size_t len)
{
    uint64_t hash = hash_bytes(bytes, len);
    return published_sure(vm, table_find(&vm->program->published, hash, bytes, len), hash, bytes, len);
}

/* Promote an existing private symbol. Reserve first so a failed
   publication leaves the name and flags untouched. */
bool program_publish(VM *vm, V sym)
{
    uint64_t *s = ptr(sym);
    if (symbol_published(sym))
        return true;
    SymbolTable *table = &vm->program->published;
    if (!symbol_table_reserve(table, table->count + 1))
        return false;
    V name = program_copy_string(vm, s[SYM_NAME]);
    if (name == V_CLEARED)
        return false;
    s[SYM_NAME] = name;
    s[SYM_CELL] = (s[SYM_CELL] & ~(UINT64_C(1) << MARK_BIT)) | UINT64_C(1) << PUBLISHED_BIT;
    size_t n = symbol_global(sym);
    if (n >= vm->program->published_global_top)
        vm->program->published_global_top = n + 1;
    symbol_table_put(table, sym);
    return true;
}

/* Reserve once for the first spawn. A retry can find symbols already
   published in the weak table. Only retire that table on success. */
bool program_publish_all(VM *vm)
{
    SymbolTable *own = &vm->own;
    SymbolTable *table = &vm->program->published;
    if (!symbol_table_reserve(table, table->count + own->count))
        return false;
    for (size_t i = 0; i < own->cap; i++)
        if (own->slots[i] && !program_publish(vm, own->slots[i]))
            return false;
    free(own->slots);
    *own = (SymbolTable){0};
    table->shared = true;
    return true;
}

/* No heap allocation while the name is in hand. Before the first
   spawn the weak table keeps the original name. Afterwards the writer
   holds shared_lock and puts a permanent name in the slot. */
static V new_symbol(VM *vm, V name, uint64_t hash, uint64_t kind)
{
    bool shared = vm->program->isolates != NULL;
    SymbolTable *table = shared ? &vm->program->published : &vm->own;
    if (!symbol_table_reserve(table, table->count + 1))
        return FAILED;
    uint64_t *p = program_symbol_slot(vm);
    if (!p)
        return FAILED;
    if (shared) {
        name = program_copy_string(vm, name);
        if (name == FAILED) {
            program_free_symbol(vm, p);
            return FAILED;
        }
        p[SYM_CELL] |= UINT64_C(1) << PUBLISHED_BIT;
    }
    p[0] = HEADER(T_SYMBOL, 0);
    p[SYM_NAME] = name;
    p[SYM_HASH] = hash;
    p[SYM_CELL] |= kind << KIND_SHIFT;
    V sym = tagged(p, TAG_SYMBOL);
    symbol_table_put(table, sym);
    return sym;
}

/* A miss in a shared table must be checked again under the lock. */
static V intern_missing(VM *vm, V name, uint64_t hash)
{
    uint64_t kind = name_kind((const unsigned char *)string_bytes(name), string_length(name));
    if (!vm->program->isolates)
        return new_symbol(vm, name, hash, kind);
    pthread_mutex_lock(&shared_lock);
    V found = table_find(&vm->program->published, hash, string_bytes(name), string_length(name));
    if (!found)
        found = new_symbol(vm, name, hash, kind);
    pthread_mutex_unlock(&shared_lock);
    return found;
}

/* A global gets a number when code names it or it is set (vm.h), the next free one; once isolates
   exist, under the lock, and with a slot in every isolate before the symbol shows it. Nothing here
   allocates in the heap. */
V *global_slot_new(VM *vm, V sym)
{
    size_t n = symbol_global(sym);
    if (n)
        return &vm->globals[n];
    bool shared = vm->program->isolates != NULL;
    if (shared) {
        pthread_mutex_lock(&shared_lock);
        if ((n = symbol_global(sym))) {
            pthread_mutex_unlock(&shared_lock);
            return &vm->globals[n];
        }
    }
    V *slot = NULL;
    if (vm->program->nfree_globals) {
        n = vm->program->free_globals[--vm->program->nfree_globals];
    } else if (vm->program->nglobals <= CELL_MASK && vm_globals_commit(vm, vm->program->nglobals + 1) &&
               isolates_commit_globals(vm->program, vm->program->nglobals + 1)) { /* before any code can use it */
        n = vm->program->nglobals;
        __atomic_store_n(&vm->program->nglobals, n + 1, __ATOMIC_RELEASE); /* collections read it */
    } else {
        n = 0;
    }
    if (n) {
        __atomic_fetch_or(&ptr(sym)[SYM_CELL], (uint64_t)n << CELL_BITS, __ATOMIC_RELEASE);
        if (symbol_published(sym) && n >= vm->program->published_global_top)
            vm->program->published_global_top = n + 1;
        slot = &vm->globals[n];
    }
    if (shared)
        pthread_mutex_unlock(&shared_lock);
    return slot;
}

/* Interns bytes that are outside the heap. Shen strings must be interned with
   intern_string, which reuses the string as the name. */
V intern(VM *vm, const char *bytes, size_t len)
{
    uint64_t hash = hash_bytes(bytes, len);
    V found = find(vm, hash, bytes, len);
    if (found)
        return found;
    V name = make_string(vm, bytes, len);
    return name == FAILED ? FAILED : intern_missing(vm, name, hash);
}

V intern_string(VM *vm, V string)
{
    uint64_t hash = hash_bytes(string_bytes(string), string_length(string));
    V found = find(vm, hash, string_bytes(string), string_length(string));
    return found ? found : intern_missing(vm, string, hash);
}

/* The symbol of that name if there is one, or []: this makes nothing. */
V symbol_find(VM *vm, const char *bytes, size_t len)
{
    uint64_t hash = hash_bytes(bytes, len);
    V s = published_sure(vm, find(vm, hash, bytes, len), hash, bytes, len);
    return s ? s : V_NIL;
}

V intern_cstr(VM *vm, const char *s) { return intern(vm, s, strlen(s)); }
