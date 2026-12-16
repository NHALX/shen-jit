/* Installing lowered code: encodes the symbolic instructions of docs/bytecode.md
   into code objects. Stage 0 loading and, later, the install primitive behind
   eval-kl share this path. The checks here are the only validation lowered
   code gets, so they cover operand shapes and ranges. */
#include "ops.h"
#include "reader.h"

#include <pthread.h>
#include <stdlib.h>
#include <string.h>

enum { MAX_CAPTURES = 4096, LOOKUP_SIZE = 512 };

typedef struct {
    VM *vm;
    LoadStats *stats;
    bool uses_proc; /* an explicit operand names the running procedure in slot 1 */
    V previous; /* installed code in permanent space, or zero */
    const char *error;
    uint32_t *buf; /* encoding buffer, outside the heap */
    size_t len, cap;
    size_t *pending; /* cells whose sealed slots need binding after this load */
    size_t npending, pending_cap;
} Loader;

static const char *const op_names[] = {
#define SJ_OP_NAME(op, name, n, roles, flow) name,
    SJ_OPCODES(SJ_OP_NAME)
#undef SJ_OP_NAME
};
const OpInfo op_info[OP_COUNT] = {
#define SJ_OP_INFO(op, name, n, roles, flow) [op] = {n, flow, roles},
    SJ_OPCODES(SJ_OP_INFO)
#undef SJ_OP_INFO
};

_Static_assert(OP_COUNT < LOOKUP_SIZE && P_COUNT < LOOKUP_SIZE, "lookup needs an empty slot");
static pthread_once_t tables_once = PTHREAD_ONCE_INIT;

/* Zero is empty. Store the index plus one. */
static uint16_t op_table[LOOKUP_SIZE], prim_table[LOOKUP_SIZE];

static void table_put(uint16_t *table, const char *name, int index)
{
    size_t i = hash_bytes(name, strlen(name)) & (LOOKUP_SIZE - 1);
    while (table[i])
        i = (i + 1) & (LOOKUP_SIZE - 1);
    table[i] = index + 1;
}

static void init_tables(void)
{
    for (int i = 0; i < OP_COUNT; i++)
        table_put(op_table, op_names[i], i);
    for (int i = 0; i < P_COUNT; i++)
        table_put(prim_table, primitive_table[i].name, i);
}

static int lookup(const uint16_t *table, V symbol)
{
    if (!is_symbol(symbol))
        return -1;
    size_t i = ptr(symbol)[SYM_HASH] & (LOOKUP_SIZE - 1);
    for (; table[i]; i = (i + 1) & (LOOKUP_SIZE - 1)) {
        int index = table[i] - 1;
        const char *name = table == op_table ? op_names[index] : primitive_table[index].name;
        if (symbol_named(symbol, name))
            return index;
    }
    return -1;
}

static bool fail(Loader *l, const char *message)
{
    if (!l->error)
        l->error = message;
    return false;
}

static size_t list_length(V list)
{
    size_t n = 0;
    for (; is_pair(list); list = ptr(list)[1])
        n++;
    return list == V_NIL ? n : (size_t)-1;
}

static V nth(V list, size_t i)
{
    while (i--)
        list = ptr(list)[1];
    return ptr(list)[0];
}

static bool emit(Loader *l, uint64_t word)
{
    if (word > UINT32_MAX)
        return fail(l, "operand out of range");
    uint32_t *buf = grow_array(l->buf, &l->cap, l->len, sizeof *buf, 256);
    if (!buf)
        return fail(l, "out of memory");
    l->buf = buf;
    l->buf[l->len++] = (uint32_t)word;
    return true;
}

static bool small_int(V v, uint64_t limit, uint64_t *out)
{
    if (!is_fix(v) || fixval(v) < 0 || (uint64_t)fixval(v) >= limit)
        return false;
    *out = (uint64_t)fixval(v);
    return true;
}

static bool byte_count(Loader *l, V v, uint64_t *out, const char *limit_error)
{
    if (is_fix(v) && fixval(v) > 255)
        return fail(l, limit_error);
    return small_int(v, 256, out);
}

/* An operand: a slot, or (const K), encoded with OPERAND_CONST. */
static bool operand(V v, uint64_t frame, uint64_t nconst, uint64_t *out)
{
    if (is_pair(v)) {
        if (list_length(v) != 2 || !symbol_named(nth(v, 0), "const") || !small_int(nth(v, 1), nconst, out))
            return false;
        *out |= OPERAND_CONST;
        return true;
    }
    return small_int(v, frame, out);
}

/* The constant slot of sealed calls to sym, cached on the program by cell index.
   It holds sym until finish_load (or the first call) puts the procedure there. */
static bool sealed_slot(Loader *l, V sym, size_t *slot)
{
    Program *p = l->vm->program;
    size_t cell = symbol_cell(sym);
    if (cell >= p->sealed_cap) {
        size_t had = p->sealed_cap;
        size_t *s = grow_to(p->sealed_slot, &p->sealed_cap, cell + 1, sizeof *s, 256);
        if (!s)
            return fail(l, "out of memory");
        for (size_t i = had; i < p->sealed_cap; i++)
            s[i] = SIZE_MAX;
        p->sealed_slot = s;
    }
    /* Only a new slot needs binding. Reserve its record before making
       the slot visible, so failure cannot leave an unrecorded entry. */
    if (p->sealed_slot[cell] == SIZE_MAX) {
        size_t *t = grow_array(l->pending, &l->pending_cap, l->npending, sizeof *t, 32);
        if (!t)
            return fail(l, "out of memory");
        l->pending = t;
        if (!ra_push(&p->consts, sym, &p->sealed_slot[cell]))
            return fail(l, "out of memory");
        l->pending[l->npending++] = cell;
    }
    *slot = p->sealed_slot[cell];
    return true;
}

/* Encodes one instruction. Slots are checked against the frame size, indices
   against the code object's tables. */
static bool encode(Loader *l, V insn, uint64_t frame, uint64_t nconst, uint64_t ncode)
{
    size_t n = list_length(insn);
    if (n == (size_t)-1 || n == 0)
        return fail(l, "malformed instruction");
    int op = lookup(op_table, nth(insn, 0));
    if (op < 0)
        return fail(l, "unknown instruction");
    if (!emit(l, op))
        return false;
    uint64_t x;
    /* What reads or writes memory is laid out as prim is, in the words the JIT reads: the
       register, the primitive that raises what is wrong with it, a count and the operands. */
    if (op == OP_FLOAT_LOAD || op == OP_FLOAT_STORE) {
        uint64_t reg, m, i;
        bool store = op == OP_FLOAT_STORE;
        if (n != 4 || !small_int(nth(insn, store ? 3 : 1), FLOAT_REGISTERS, &reg) ||
            !operand(nth(insn, store ? 1 : 2), frame, nconst, &m) ||
            !operand(nth(insn, store ? 2 : 3), frame, nconst, &i))
            return fail(l, "bad operand");
        if (!emit(l, reg) || !emit(l, store ? P_SET_F64 : P_F64) || !emit(l, store ? 3 : 2) || !emit(l, m) ||
            !emit(l, i) || (store && !emit(l, m)))
            return false;
        if (m == 1 || i == 1)
            l->uses_proc = true;
        l->stats->instructions++;
        return true;
    }
    const OpInfo *info = &op_info[op];
    const char *kind = info->roles;
    size_t required = 1 + info->fixed;
    if (n < required || (n != required && op != OP_CLOSURE && op != OP_PRIM))
        return fail(l, "wrong operand count");

    V args = ptr(insn)[1];
    for (size_t i = 0; i < info->fixed; i++, args = ptr(args)[1]) {
        V v = ptr(args)[0];
        bool ok;
        switch (kind[i]) {
        case 'd': case 's': case 'a': ok = small_int(v, frame, &x); break;
        case 'o': ok = operand(v, frame, nconst, &x); break;
        case 'k': ok = small_int(v, nconst, &x); break;
        case 'c': ok = small_int(v, ncode, &x); break;
        case 'i':
            if (is_fix(v) && fixval(v) >= MAX_CAPTURES)
                return fail(l, "capture index exceeds 4095");
            ok = small_int(v, MAX_CAPTURES, &x);
            break;
        case 'u': case 'L': case 'l': case 'h': case 'b': ok = small_int(v, UINT32_MAX, &x); break;
        case 'n':
            ok = byte_count(l, v, &x, op == OP_ENTRY ? "entry has more than 255 parameters" :
                                                       "call has more than 255 arguments");
            break;
        case 'r': ok = small_int(v, FLOAT_REGISTERS, &x); break;
        case 'w': ok = small_int(v, WORD_REGISTERS, &x); break;
        case 'W': ok = operand(v, WORD_REGISTERS, nconst, &x); break;
        case 'v': case 'V': ok = small_int(v, VECTOR_REGISTERS, &x); break;
        case 'p': {
            int p = lookup(prim_table, v);
            if (p < 0 || primitive_table[p].arity != n - required)
                return fail(l, "unknown primitive or wrong arity");
            x = (uint64_t)p;
            ok = true;
            break;
        }
        case 'f': case 'F':
            ok = is_symbol(v);
            if (ok && kind[i] == 'F') {
                size_t slot = 0;
                ok = sealed_slot(l, v, &slot);
                x = slot;
            } else if (ok) {
                x = symbol_cell(v);
                symbol_mark_called(v); /* the code holds its cell */
            }
            break;
        default: return fail(l, "unknown operand kind");
        }
        if (!ok || !emit(l, x))
            return fail(l, "bad operand");
        if (x == 1 && strchr("dsao", kind[i]))
            l->uses_proc = true;
    }

    if (op >= OP_CALL && op <= OP_TAIL_CALL_VALUE) {
        /* The window A, A+1 and A+2..A+1+N must lie inside the frame. */
        int64_t a = fixval(nth(insn, op <= OP_CALL_VALUE ? 2 : 1));
        int64_t count = fixval(nth(insn, n - 1));
        if ((uint64_t)(a + 1 + count) >= frame)
            return fail(l, "call window outside the frame");
    }
    if (op == OP_PRIM || op == OP_CLOSURE) {
        if (op == OP_CLOSURE && n - required > MAX_CAPTURES)
            return fail(l, "closure has more than 4096 captures");
        if (!emit(l, n - required))
            return false;
        for (; args != V_NIL; args = ptr(args)[1]) {
            V v = ptr(args)[0];
            bool ok = op == OP_PRIM ? operand(v, frame, nconst, &x) : small_int(v, frame, &x);
            if (!ok || !emit(l, x))
                return fail(l, "bad operand");
            if (x == 1)
                l->uses_proc = true;
        }
    }
    l->stats->instructions++;
    return true;
}

/* Labels are defined once and every target is defined, so native code never
   jumps to an undefined label; and code ends in a transfer, so it never runs
   off its end. */
static bool finish_instructions(Loader *l, size_t codes, size_t ncode)
{
    enum { UNSEEN, LABEL, LOOP };
    enum { UNUSED, EMPTY, CAPTURES };
    const uint32_t *buf = l->buf;
    size_t len = l->len, last = 0;
    uint32_t nlabels = 0;
    for (size_t i = 0; i < len; i += insn_length(buf + i))
        if ((buf[i] == OP_LABEL || buf[i] == OP_LOOP) && buf[i + 1] >= nlabels)
            nlabels = buf[i + 1] + 1;
    if (nlabels > (1u << 20))
        return fail(l, "too many labels");
    unsigned char small[256];
    size_t need = nlabels + ncode;
    unsigned char *labels = need <= sizeof small ? memset(small, 0, need) : calloc(need, 1);
    if (!labels)
        return fail(l, "out of memory");
    unsigned char *uses = labels + nlabels;
    /* Record definitions and closure uses. An again needs a loop already
       seen. Other jumps may go forward, so check those in the next pass. */
    bool ok = len > 0;
    for (size_t i = 0; ok && i < len; i += insn_length(buf + i)) {
        last = i;
        const uint32_t *p = buf + i;
        if (*p == OP_LABEL || *p == OP_LOOP) {
            ok = labels[p[1]] == UNSEEN;
            labels[p[1]] = *p == OP_LOOP ? LOOP : LABEL;
        } else if (*p == OP_AGAIN)
            ok = p[1] < nlabels && labels[p[1]] == LOOP;
        else if (*p == OP_ENTRY)
            ok = i == 0;
        else if (*p == OP_CLOSURE && uses[p[2]] != CAPTURES)
            uses[p[2]] = p[3] ? CAPTURES : EMPTY;
    }
    for (size_t i = 0; ok && i < len; i += insn_length(buf + i)) {
        const OpInfo *info = &op_info[buf[i]];
        if (info->flow & FLOW_JUMP) {
            uint32_t target = buf[i + info->fixed];
            ok = target < nlabels && labels[target] != UNSEEN;
        }
    }
    if (!ok || (op_info[buf[last]].flow & FLOW_NEXT))
        ok = fail(l, "bad control flow: labels or the final instruction");
    /* A slot used only for closures without captures holds the closure itself.
       Hand-written code may use it both ways and must keep the code. */
    for (size_t i = 0; ok && i < ncode; i++)
        if (uses[i] == EMPTY) {
            V *slot = ra_at(&l->vm->program->consts, codes + i);
            *slot = make_closure(l->vm, *slot, 0, NULL);
            if (*slot == V_CLEARED)
                ok = fail(l, "out of memory");
        }
    if (labels != small)
        free(labels);
    return ok;
}

/* Share an identical leaf, whose constants same_constants has checked, or
   a loop back to this very code object. A self jump bypasses the procedure
   lookup. If the loop can observe slot 1, an old closure must take the call
   to the new procedure. */
static bool reusable(Loader *l, V name, V body, size_t arity, size_t frame, size_t bytes)
{
    V *old = ptr(l->previous);
    if (old[CODE_NAME] != name || old[CODE_ARITY] != arity || old[CODE_FRAME] != frame)
        return false;
    V packed = old[CODE_BYTECODE];
    if (string_length(packed) != bytes || memcmp(string_bytes(packed), l->buf + l->len, bytes))
        return false;
    for (size_t i = 0; i < l->len; i += insn_length(l->buf + i)) {
        unsigned op = l->buf[i];
        if (op == OP_TAIL_CALL && is_symbol(name) && l->buf[i + 2] == symbol_cell(name) &&
            l->buf[i + 3] == arity && !l->uses_proc && old[CODE_INLINE] == body)
            continue;
        if ((op >= OP_CALL && op <= OP_TAIL_CALL_VALUE) || op == OP_INLINE || op == OP_CAPTURE ||
            (op == OP_PRIM && (l->buf[i + 2] == P_INLINEDP || l->buf[i + 2] == P_APPLY)))
            return false;
    }
    return true;
}

/* Whether a list of n constants holds the very values of the code being
   replaced: equal strings or lists may still have distinct identities. */
static bool same_constants(Loader *l, V consts, size_t n)
{
    V *old = ptr(l->previous);
    if (old[CODE_NCONST] != n || old[CODE_NCODE])
        return false;
    for (size_t i = 0; i < n; i++, consts = ptr(consts)[1])
        if (ptr(consts)[0] != *ra_at(&l->vm->program->consts, old[CODE_CBASE] + i))
            return false;
    return true;
}

/* Reserving slots cannot collect. Nested code fills the remaining slots. */
static size_t reserve_constants(VM *vm, V consts, size_t n, size_t ncode)
{
    size_t base = vm_consts_alloc(vm, n + ncode);
    if (base != SIZE_MAX)
        for (size_t i = 0; i < n; i++, consts = ptr(consts)[1])
            *ra_at(&vm->program->consts, base + i) = ptr(consts)[0];
    return base;
}

static V build_code(Loader *l, V form)
{
    VM *vm = l->vm;
    uint64_t arity, frame;
    /* (code Name Arity Frame Constants Instructions Codes [Inline]) */
    size_t n = list_length(form), nconst, ncode;
    if ((n != 7 && n != 8) || !symbol_named(nth(form, 0), "code") ||
        !byte_count(l, nth(form, 2), &arity, "function has more than 255 parameters") ||
        !small_int(nth(form, 3), 1u << 20, &frame) ||
        frame < arity + 2 || (nconst = list_length(nth(form, 4))) == (size_t)-1 ||
        list_length(nth(form, 5)) == (size_t)-1 || (ncode = list_length(nth(form, 6))) == (size_t)-1) {
        fail(l, "malformed code object");
        return V_CLEARED;
    }
    vm_root(vm, &form);
    V result = V_CLEARED;
    /* A matching leaf can defer reserving slots until reuse fails. */
    if (l->previous && (ncode || !same_constants(l, nth(form, 4), nconst)))
        l->previous = 0;
    size_t cbase = SIZE_MAX;
    if (!l->previous) {
        cbase = reserve_constants(vm, nth(form, 4), nconst, ncode);
        if (cbase == SIZE_MAX)
            goto done;
    }
    l->stats->constants += nconst;
    if (ncode) {
        V codes = nth(form, 6);
        vm_root(vm, &codes);
        for (size_t i = 0; i < ncode; i++, codes = ptr(codes)[1]) {
            V nested = build_code(l, ptr(codes)[0]);
            if (nested == V_CLEARED)
                break;
            *ra_at(&vm->program->consts, cbase + nconst + i) = nested;
        }
        vm_unroot(vm, 1);
        if (l->error)
            goto done;
    }

    l->len = 0;
    for (V insns = nth(form, 5); insns != V_NIL; insns = ptr(insns)[1])
        if (!encode(l, ptr(insns)[0], frame, nconst, ncode))
            goto done;
    if (!finish_instructions(l, ncode ? cbase + nconst : 0, ncode))
        goto done;
    /* entry N L: a call with N arguments starts at L, with them in slots
       2 to N+1. The code's arity word carries N above the arity. */
    if (l->buf[0] == OP_ENTRY) {
        if (l->buf[1] <= arity || frame < l->buf[1] + 2u) {
            fail(l, "entry outside the frame or not above the arity");
            goto done;
        }
        arity |= (uint64_t)l->buf[1] << 32;
    }
    /* Pack after the instructions, which reusable still needs to scan.
       Round the worst case of five bytes per word up to whole words. */
    size_t extra = (5 * l->len + sizeof *l->buf - 1) / sizeof *l->buf;
    uint32_t *buf = grow_to(l->buf, &l->cap, l->len + extra, sizeof *buf, 256);
    if (!buf)
        goto done;
    l->buf = buf;
    uint8_t *packed = (uint8_t *)(buf + l->len);
    size_t packed_len = bytecode_pack(buf, l->len, packed);
    V body = n == 8 ? nth(form, 7) : V_NIL;
    if (l->previous && reusable(l, nth(form, 1), body, arity, frame, packed_len)) {
        /* Keep a fresh inline body for identity tests. The old permanent
           range needs no tracking, and build_closure still makes a new procedure. */
        V *old = ptr(l->previous);
        result = body == old[CODE_INLINE] ? l->previous :
                 make_code(vm, old[CODE_NAME], old[CODE_BYTECODE], arity, frame, old[CODE_CBASE], nconst, 0, body);
        goto done;
    }
    if (l->previous) {
        l->previous = 0;
        cbase = reserve_constants(vm, nth(form, 4), nconst, 0);
        if (cbase == SIZE_MAX)
            goto done;
    }
    V bytes = make_bytes(vm, packed, packed_len);
    if (bytes == V_CLEARED)
        goto done;
    l->stats->bytecode_bytes += packed_len;
    result = make_code(vm, nth(form, 1), bytes, arity, frame, cbase, nconst, ncode,
                       n == 8 ? nth(form, 7) : V_NIL);
    if (result != V_CLEARED)
        vm_track_code(vm->program, ptr(result), OWNED); /* its slots go with it from now on */
    if (frame > vm->program->max_frame)
        vm->program->max_frame = frame;
    l->stats->codes++;
done:
    vm_unroot(vm, 1);
    if (result == V_CLEARED) {
        if (cbase != SIZE_MAX)
            vm_consts_release(vm, cbase, nconst + ncode);
        fail(l, "cannot build code object");
    }
    return result;
}

static V build_closure(Loader *l, V code_form)
{
    V code = build_code(l, code_form);
    if (code == V_CLEARED)
        return V_CLEARED;
    V closure = make_closure(l->vm, code, 0, NULL);
    if (closure == V_CLEARED)
        fail(l, "out of memory");
    return closure;
}

static bool is_defun_form(V form)
{
    return list_length(form) == 3 && symbol_named(nth(form, 0), "defun") && is_symbol(nth(form, 1));
}

/* Binds sealed calls added by this load to the current function bindings of
   their targets. A target not defined yet keeps its symbol in the slot when
   forward is true: the first call binds it (jit.c); at stage 0 every target
   must exist. A slot left unbound, or added by a load that failed, leaves the
   program's cache and stays this load's: a later load would otherwise bind it
   under callers whose first call would find another definition. So a slot that
   loads share is always bound to its target's current definition, and a
   redefinition takes it out of the cache (program_install). */
static void finish_load(Loader *l, bool forward)
{
    Program *p = l->vm->program;
    for (size_t i = 0; i < l->npending; i++) {
        size_t cell = l->pending[i];
        V target = *cell_function(l->vm, cell);
        if (!l->error && is_proc(target))
            *ra_at(&p->consts, p->sealed_slot[cell]) = target;
        else {
            if (!forward)
                fail(l, "sealed call to a function that is not defined");
            p->sealed_slot[cell] = SIZE_MAX;
        }
    }
    free(l->buf);
    free(l->pending);
}

bool load_stage0(VM *vm, const char *text, size_t len, LoadStats *stats, const char **error)
{
    return load_stage0_sealed(vm, text, len, len, stats, error);
}

/* Definitions that start before seal_until are sealed: the kernel, port code
   and the lowerer. Stage 1 puts the extensions after them, so they stay open,
   as their own tests reload their sources. */
bool load_stage0_sealed(VM *vm, const char *text, size_t len, size_t seal_until, LoadStats *stats,
                        const char **error)
{
    pthread_once(&tables_once, init_tables);
    Loader l = {.vm = vm, .stats = stats};
    Reader r = {vm, text, text + len, NULL, false};
    V form = V_NIL;
    vm_root(vm, &form);
    while (!l.error && !reader_at_end(&r)) {
        size_t at = (size_t)(r.p - text);
        form = reader_read(&r);
        if (form == V_CLEARED) {
            fail(&l, r.error);
            break;
        }
        if (!is_defun_form(form)) {
            fail(&l, "expected (defun Name Code)");
            break;
        }
        V closure = build_closure(&l, nth(form, 2));
        if (closure == V_CLEARED)
            break;
        const char *why = NULL;
        closure = program_promote(vm, closure, &why);
        if (closure == V_CLEARED) {
            fail(&l, why);
            break;
        }
        if (!program_define(vm, symbol_cell(nth(form, 1)), closure)) {
            fail(&l, "out of memory");
            break;
        }
        if (at < seal_until)
            symbol_seal(nth(form, 1));
        stats->defuns++;
    }
    vm_unroot(vm, 1);
    /* Sealed calls bind once everything is loaded, so they may refer forward. */
    finish_load(&l, false);
    *error = l.error;
    return !l.error;
}

/* The install primitive behind eval-kl: (defun F Code) publishes F and
   returns it; a code object returns a closure of it. Nothing is published
   unless the whole definition was built and its sealed calls bound. */
V sj_install(VM *vm, V form)
{
    pthread_once(&tables_once, init_tables);
    LoadStats stats = {0};
    Loader l = {.vm = vm, .stats = &stats};
    if (!vm_is_builder(vm))
        return sj_raise(vm, "only the builder can define functions");
    vm_root(vm, &form);
    bool defun = is_defun_form(form);
    V result = V_CLEARED;
    if (defun && symbol_sealed(nth(form, 1))) {
        V name = nth(form, 1);
        vm_unroot(vm, 1);
        return sj_raise_value(vm, "~S is sealed and cannot be redefined", name);
    }
    /* The program is fixed while other isolates run, as they run it (isolate.c). */
    if (defun && isolates_running(vm->program)) {
        vm_unroot(vm, 1);
        return sj_raise(vm, "the program cannot change while other isolates run");
    }
    if (defun) {
        V name = nth(form, 1);
        V f = *cell_function(vm, symbol_cell(name));
        if (is_proc(f) && hdr_type(ptr(f)[0]) == T_CLOSURE && ptr(ptr(f)[CLO_CODE])[CODE_NAME] == name)
            l.previous = ptr(f)[CLO_CODE];
        result = build_closure(&l, nth(form, 2));
    } else if (is_pair(form) && symbol_named(nth(form, 0), "code"))
        result = build_closure(&l, form);
    else
        fail(&l, "install: expected (defun Name Code) or a code object");
    finish_load(&l, true);
    const char *refused = NULL;
    if (!l.error && defun) {
        result = program_promote(vm, result, &refused);
        if (result != V_CLEARED && l.previous && ptr(result)[CLO_CODE] != l.previous)
            ptr(ptr(result)[CLO_CODE])[CODE_NATIVE] = ptr(l.previous)[CODE_NATIVE];
        if (result != V_CLEARED && !program_install(vm, nth(form, 1), result))
            refused = "out of memory";
        result = nth(form, 1);
    }
    vm_unroot(vm, 1);
    if (refused)
        return sj_raise_text_value(vm, refused, result);
    return l.error ? sj_raise(vm, l.error) : result;
}
