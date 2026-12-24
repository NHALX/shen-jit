/* Starting the executable or an embedded session from the same kernel image. */
#include "startup.h"
#include "jit.h"
#include <errno.h>

/* For testing: collect after every N words allocated, from as soon as the VM exists, so that
   startup is tested too. Unset or empty is none. */
bool sj_set_stress(VM *vm)
{
    const char *text = getenv("SHEN_JIT_GC_STRESS");
    char *end = NULL;
    errno = 0;
    unsigned long n = text && *text ? strtoul(text, &end, 10) : 0;
    if (end && (text[0] < '0' || text[0] > '9' || errno || *end)) {
        fprintf(stderr, "shen-jit: SHEN_JIT_GC_STRESS is not a count: %s\n", text);
        return false;
    }
    vm->stress = n;
    return true;
}

/* A setting that names files, as UTF-8 on Windows too, where getenv would give it in the ANSI code
   page. It is read once a run, and kept. */
const char *sj_path_setting(const char *name)
{
#ifdef _WIN32
    return win_getenv(name);
#else
    return getenv(name);
#endif
}

/* slot is a rooted global or stack slot. Read its list after making
   the string, since that allocation can move the list. */
bool sj_push_string(VM *vm, V *slot, const char *text, size_t len)
{
    V s = make_string(vm, text, len);
    if (s == V_CLEARED)
        return false;
    *slot = make_pair(vm, s, *slot);
    return *slot != V_CLEARED;
}

/* The directories modules are looked for under, in order (docs/modules.md): those SHEN_JIT_PATH
   lists, then lib/ beside the executable or library, then the source tree's lib/ relative
   to build/legacy/ for the executable or build/ for the library. Recompute them for each run. */
static bool set_module_roots(VM *vm, const char *self)
{
    V *slot = reserve_global_slot(vm, "shen-jit.*module-roots*");
    if (!slot)
        return false;
    *slot = V_NIL;
    const char *end = self + strlen(self);
    while (end > self && end[-1] != '/' && end[-1] != '\\')
        end--;
    const char *dir = end > self ? self : ".";
    int dir_len = end > self ? (int)(end - self - 1) : 1;
    char root[4096];
    const char *installed[] = {SJ_SHARED ? "/../lib" : "/../../lib", "/lib"};
    for (int i = 0; i < 2; i++) {
        int n = snprintf(root, sizeof root, "%.*s%s", dir_len, dir, installed[i]);
        if (n < 0 || (size_t)n >= sizeof root || !sj_push_string(vm, slot, root, (size_t)n))
            return false;
    }
#ifdef _WIN32
    const char separator = ';';
#else
    const char separator = ':';
#endif
    const char *path = sj_path_setting("SHEN_JIT_PATH");
    const char *at = path ? path + strlen(path) : NULL;
    while (at && at > path) { /* from the last entry to the first, as each goes in front */
        const char *start = at;
        while (start > path && start[-1] != separator)
            start--;
        if (at > start && !sj_push_string(vm, slot, start, (size_t)(at - start)))
            return false;
        at = start > path ? start - 1 : path;
    }
    return true;
}

/* A size setting in words: bytes, or with K, M or G, rounded up to a word. 0 when it is not set or
   empty. SIZE_MAX for an invalid setting. */
static size_t size_setting(const char *name)
{
    const char *text = getenv(name);
    if (!text || !*text)
        return 0;
    char *unit;
    errno = 0;
    unsigned long long bytes = strtoull(text, &unit, 10);
    int shift = *unit == 'K' || *unit == 'k' ? 10 : *unit == 'M' || *unit == 'm' ? 20
              : *unit == 'G' || *unit == 'g' ? 30 : 0;
    if (text[0] < '0' || text[0] > '9' || errno || unit[shift != 0] || bytes > (SIZE_MAX - 7) >> shift) {
        fprintf(stderr, "shen-jit: %s is not a size: %s\n", name, text);
        return SIZE_MAX;
    }
    return (size_t)(((bytes << shift) + 7) / sizeof(uint64_t));
}

VM *sj_start(const char *image, const char *self)
{
    size_t semispace = size_setting("SHEN_JIT_SEMISPACE");
    /* A limit below the first semispace starts the heap at the limit: the reserve for small
       objects is a tenth of the semispace, and for large ones a tenth of the limit, which must be
       one. A heap the image or SHEN_JIT_SEMISPACE makes larger raises the limit to it, below. */
    size_t max_heap = size_setting("SHEN_JIT_MAX_HEAP");
    if (semispace == SIZE_MAX || max_heap == SIZE_MAX)
        return NULL;
    size_t start = semispace ? semispace : 1 << 22;
    if (max_heap && !semispace && max_heap < start)
        start = max_heap;
    Jit *jit = jit_create();
    VM *vm = jit ? image_load(image, start, 1 << 16, jit_compile_stub(jit), jit_foreign_stub(jit)) : NULL;
    if (!vm) {
        if (!SJ_SHARED)
            fprintf(stderr, "shen-jit: cannot load an image from %s\n", image);
        jit_dispose(jit);
        return NULL;
    }
    jit_attach(vm, jit);
    vm->self = self;
    vm_note_main_stack(vm);
    if (!sj_set_stress(vm) || !set_module_roots(vm, self))
        goto fail;
    /* The datatypes the image starts with, which every module's typechecked sources see besides
       their own and those of the modules they require (docs/modules.md). Lists are not changed in
       place, so this keeps them as they are now. */
    V *startup = reserve_global_slot(vm, "shen-jit.*startup-datatypes*");
    if (!startup)
        goto fail;
    V types = intern_cstr(vm, "shen.*datatypes*");
    if (types == V_CLEARED)
        goto fail;
    V datatypes = global_value(vm, types);
    *startup = datatypes == V_CLEARED ? V_NIL : datatypes;
    vm->max_words = max_heap && max_heap < vm->space_words ? vm->space_words : max_heap;
    return vm;

fail:
    jit_destroy(vm);
    vm_destroy(vm);
    return NULL;
}
