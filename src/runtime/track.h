/* Open inline guards and self loops already
   have a fallback jump. Exchange that jump with the live bytes, keeping
   the patch linked so untrack can undo it and redefinition can retire it. */
static void swap_patch(Patch *p)
{
#if defined __APPLE__ && (defined SLJIT_CONFIG_ARM_64 && SLJIT_CONFIG_ARM_64)
    pthread_jit_write_protect_np(0);
#endif
    uint8_t old[sizeof p->bytes] = {0};
    memcpy(old, p->at, p->size);
    memcpy(p->at, p->bytes, p->size);
    memcpy(p->bytes, old, p->size);
#if defined __APPLE__ && (defined SLJIT_CONFIG_ARM_64 && SLJIT_CONFIG_ARM_64)
    pthread_jit_write_protect_np(1);
#endif
    __builtin___clear_cache((char *)p->at, (char *)p->at + p->size);
}

static void swap_calls(Jit *jit, size_t cell)
{
    for (Link *l = jit->patches[cell % PATCH_BUCKETS]; l; l = l->next)
        if (((Patch *)l)->cell == cell)
            swap_patch((Patch *)l);
}

/* Two ordinary constant roots keep the moving closures alive. Nothing
   to scan in a VM that has never enabled tracking. */
typedef struct Track {
    struct Track *next;
    size_t cell, roots;
    V proc; /* permanent program space */
} Track;

static Track **tracking(Jit *jit, size_t cell)
{
    Track **link = &jit->tracking;
    while (*link && (*link)->cell != cell)
        link = &(*link)->next;
    return link;
}

/* Prepare a new body before publishing it, including callers compiled
   while their targets are tracked. Only wrapper calls hide a frame. */
static void track_compiled(Jit *jit, Native *body, bool wrapper)
{
    Site *sites = (Site *)(body + 1);
    if (wrapper)
        for (size_t i = 0; i < body->nsites; i++)
            if (sites[i].window)
                sites[i].window |= TRACK_WINDOW;
    Patch *patch = (Patch *)(sites + body->nsites);
    for (size_t i = 0; i < body->npatches; i++)
        if (*tracking(jit, patch[i].cell))
            swap_patch(&patch[i]);
}

static void untrack(VM *vm, size_t cell)
{
    Jit *jit = vm->program->jit;
    Track **link = tracking(jit, cell);
    Track *t = *link;
    if (!t)
        return;
    swap_calls(jit, cell);
    V code = ptr(t->proc)[CLO_CODE];
    uintptr_t entry = ptr(code)[CODE_NATIVE];
    ptr(t->proc)[PROC_ENTRY] = entry ? entry : (uintptr_t)jit->compile;
    vm_consts_release(vm, t->roots, 2);
    *link = t->next;
    free(t);
    if (!jit->tracking)
        vm->program->redefine = redefine;
}

static V *tracking_list(VM *vm)
{
    V list = symbol_find(vm, "shen.*tracking*", sizeof "shen.*tracking*" - 1);
    return list == V_NIL ? NULL : global_slot(vm, list);
}

/* Publish a fresh list before removing a record. A previous (tracked)
   result may still be held by the user. Allocate once so failure leaves
   both the list and the native patches unchanged. */
static bool stop_tracking(VM *vm, size_t cell)
{
    Jit *jit = vm->program->jit;
    if (!*tracking(jit, cell))
        return true;
    size_t n = 0;
    for (Track *t = jit->tracking; t; t = t->next)
        n += t->cell != cell;
    V *pairs = n ? vm_alloc(vm, 2 * n) : NULL;
    if (n && !pairs)
        return false;
    size_t i = 0;
    for (Track *t = jit->tracking; t; t = t->next) {
        if (t->cell == cell)
            continue;
        pairs[i] = ptr(ptr(t->proc)[CLO_CODE])[CODE_NAME];
        pairs[i + 1] = i + 2 == 2 * n ? V_NIL : tagged(pairs + i + 2, TAG_PAIR);
        i += 2;
    }
    *tracking_list(vm) = n ? tagged(pairs, TAG_PAIR) : V_NIL;
    untrack(vm, cell);
    return true;
}

static bool redefine_tracking(VM *vm, size_t cell, V proc)
{
    return stop_tracking(vm, cell) && redefine(vm, cell, proc);
}

V jit_track(VM *vm, V name, V wrapper)
{
    Program *program = vm->program;
    Jit *jit = program->jit;
    size_t cell = symbol_cell(name);
    Track *old = *tracking(jit, cell);
    if (wrapper == V_CLEARED) {
        if (!old || vm->fp[1] != *ra_at(&program->consts, old->roots))
            return sj_raise(vm, "missing tracking target");
        return *ra_at(&program->consts, old->roots + 1);
    }
    if (isolates_running(program))
        return sj_raise(vm, "cannot change tracking while other isolates run");
    if (wrapper == V_NIL)
        return stop_tracking(vm, cell) ? name : sj_raise(vm, "out of memory");
    V proc = *cell_function(vm, cell);
    if (symbol_sealed(name))
        return sj_raise_value(vm, "~S is sealed and cannot be tracked", name);
    if (!PATCH_SELF || !is_proc(proc) || !in_program(vm, ptr(proc)) ||
        hdr_type(ptr(proc)[0]) != T_CLOSURE || hdr_size(ptr(proc)[0]) ||
        ptr(ptr(proc)[CLO_CODE])[CODE_NAME] != name ||
        !is_proc(wrapper) || in_program(vm, ptr(wrapper)) ||
        hdr_type(ptr(wrapper)[0]) != T_CLOSURE || hdr_size(ptr(wrapper)[0]) ||
        ptr(ptr(wrapper)[CLO_CODE])[CODE_NATIVE] ||
        !symbol_named(ptr(ptr(wrapper)[CLO_CODE])[CODE_NAME], "shen-jit.track-wrapper"))
        return sj_raise(vm, "tracking needs an open Shen definition");
    if (old)
        return name;
    V code = ptr(proc)[CLO_CODE];
    if (ptr(code)[CODE_ARITY] != ptr(ptr(wrapper)[CLO_CODE])[CODE_ARITY])
        return sj_raise(vm, "tracking arity mismatch");
    V *list = tracking_list(vm);
    if (!list)
        return sj_raise(vm, "tracking is not initialized");
    vm_root(vm, &wrapper);
    V names = make_pair(vm, name, *list);
    vm_root(vm, &names);
    /* Keep the installed procedure as the file key across a collection,
       untrack or redefinition while this call is still on the stack. */
    V original = names == V_CLEARED ? V_CLEARED :
                 make_closure(vm, code, program->origins ? 1 : 0, &proc);
    vm_unroot(vm, 2);
    if (original == V_CLEARED)
        return sj_raise(vm, "out of memory");
    Track *t = malloc(sizeof *t);
    if (!t)
        return sj_raise(vm, "out of memory");
    bool ok;
    size_t roots = vm_consts_alloc(vm, 2, &ok);
    if (!ok) {
        free(t);
        return sj_raise(vm, "out of memory");
    }
    *ra_at(&program->consts, roots) = wrapper;
    *ra_at(&program->consts, roots + 1) = original;
    if (!jit->tracking)
        program->redefine = redefine_tracking;
    *t = (Track){jit->tracking, cell, roots, proc};
    jit->tracking = t;
    *list = names;
    swap_calls(jit, cell);
    ptr(proc)[PROC_ENTRY] = (uintptr_t)jit->compile;
    return name;
}

/* Image writers terminate the builder. Tracking belongs to this session,
   never to the image. Release the temporary roots before the final GC. */
bool jit_end_tracking(VM *vm)
{
    Jit *jit = vm->program->jit;
    if (!jit)
        return true;
    if (jit->tracking && isolates_running(vm->program)) {
        fprintf(stderr, "shen-jit: cannot end tracking while other isolates run\n");
        return false;
    }
    while (jit->tracking)
        untrack(vm, jit->tracking->cell);
    V *list = tracking_list(vm);
    V depth = symbol_find(vm, "shen.*call*", sizeof "shen.*call*" - 1);
    if (list)
        *list = V_NIL;
    if (depth != V_NIL && global_slot(vm, depth))
        *global_slot(vm, depth) = fix(0);
    return true;
}
