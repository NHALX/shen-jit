/* The opcode table (docs/bytecode.md). Encoded code is a sequence of 32-bit words:
   the opcode, then its operands. CLOSURE and PRIM carry their operand count
   before the variable part. */
#ifndef SJ_OPS_H
#define SJ_OPS_H

#include "vm.h"

/* X(opcode, name, roles in encoded order, flow).
   d destination slot (always first), s source slot, o slot or constant, a call window,
   k relative constant, c nested code, i capture, p primitive, n argument count, u inline span,
   f absolute function cell, F absolute sealed-call slot, L label definition, l label target,
   h loop head, b loop back edge, r float register, w/v word/vector destination, W word or
   constant, V vector source. The register instructions start at OP_LOOP. */
#define SJ_OPCODES(X)                                                                   \
    X(OP_MOVE,                 "move",                 "ds", FLOW_NEXT)                 \
    X(OP_CONST,                "const",                "dk", FLOW_NEXT)                 \
    X(OP_CAPTURE,              "capture",              "di", FLOW_NEXT)                 \
    X(OP_CLOSURE,              "closure",              "dc", FLOW_NEXT)                 \
    X(OP_PRIM,                 "prim",                 "dp", FLOW_NEXT)                 \
    X(OP_LABEL,                "label",                "L", FLOW_NEXT)                  \
    X(OP_JUMP,                 "jump",                 "l", FLOW_JUMP)                  \
    X(OP_JUMP_IF_FALSE,        "jump-if-false",        "ol", FLOW_SPLIT)                \
    X(OP_CALL,                 "call",                 "dafn", FLOW_NEXT)               \
    X(OP_CALL_SEALED,          "call-sealed",          "daFn", FLOW_NEXT)               \
    X(OP_CALL_VALUE,           "call-value",           "dan", FLOW_NEXT)                \
    X(OP_TAIL_CALL,            "tail-call",            "afn", FLOW_STOP)                \
    X(OP_TAIL_CALL_SEALED,     "tail-call-sealed",     "aFn", FLOW_STOP)                \
    X(OP_TAIL_CALL_VALUE,      "tail-call-value",      "an", FLOW_STOP)                 \
    X(OP_RETURN,               "return",               "o", FLOW_STOP)                  \
    X(OP_PUSH_HANDLER,         "push-handler",         "l", FLOW_SPLIT)                 \
    X(OP_PUSH_INTERRUPT_HANDLER, "push-interrupt-handler", "l", FLOW_SPLIT)             \
    X(OP_PUSH_ALL_HANDLER,       "push-all-handler",       "l", FLOW_SPLIT)             \
    X(OP_PUSH_CLEANUP_HANDLER,   "push-cleanup-handler",   "l", FLOW_SPLIT)             \
    X(OP_POP_HANDLER,          "pop-handler",          "", FLOW_NEXT)                   \
    X(OP_EXCEPTION,            "exception",            "d", FLOW_NEXT)                  \
    X(OP_ENTRY,                "entry",                "nl", FLOW_SPLIT)                \
    X(OP_JUMP_UNLESS_ENTRY,    "jump-unless-entry",    "snl", FLOW_SPLIT)               \
    X(OP_INLINE,               "inline",               "fu", FLOW_NEXT)                 \
    X(OP_LOOP,                 "loop",                 "h", FLOW_NEXT)                  \
    X(OP_AGAIN,                "again",                "b", FLOW_JUMP)                  \
    X(OP_FLOAT_NUMBER,         "float-number",         "ro", FLOW_NEXT)                 \
    X(OP_FLOAT_BOX,            "float-box",            "dr", FLOW_NEXT)                 \
    X(OP_FLOAT_MOVE,           "float-move",           "rr", FLOW_NEXT)                 \
    X(OP_FLOAT_NEG,            "float-neg",            "rr", FLOW_NEXT)                 \
    X(OP_FLOAT_ABS,            "float-abs",            "rr", FLOW_NEXT)                 \
    X(OP_FLOAT_SQRT,           "float-sqrt",           "rr", FLOW_NEXT)                 \
    X(OP_FLOAT_ADD,            "float+",               "rrr", FLOW_NEXT)                \
    X(OP_FLOAT_SUB,            "float-",               "rrr", FLOW_NEXT)                \
    X(OP_FLOAT_MUL,            "float*",               "rrr", FLOW_NEXT)                \
    X(OP_FLOAT_DIV,            "float/",               "rrr", FLOW_NEXT)                \
    X(OP_FLOAT_UNLESS_LT,      "float-unless<",        "rrl", FLOW_SPLIT)               \
    X(OP_FLOAT_UNLESS_GT,      "float-unless>",        "rrl", FLOW_SPLIT)               \
    X(OP_FLOAT_UNLESS_LE,      "float-unless<=",       "rrl", FLOW_SPLIT)               \
    X(OP_FLOAT_UNLESS_GE,      "float-unless>=",       "rrl", FLOW_SPLIT)               \
    X(OP_FLOAT_UNLESS_EQ,      "float-unless=",        "rrl", FLOW_SPLIT)               \
    X(OP_FLOAT_LOAD,           "float-load",           "roo", FLOW_NEXT)                \
    X(OP_FLOAT_STORE,          "float-store",          "oor", FLOW_NEXT)                \
    X(OP_FLOAT_LOAD_AT,        "float-load-at",        "roW", FLOW_NEXT)                \
    X(OP_FLOAT_STORE_AT,       "float-store-at",       "oWr", FLOW_NEXT)                \
    X(OP_FLOAT_FROM_WORD,      "float-from-word",      "rW", FLOW_NEXT)                 \
    X(OP_WORD_FROM_FLOAT,      "word-from-float",      "wr", FLOW_NEXT)                 \
    X(OP_WORD_NUMBER,          "word-number",          "wo", FLOW_NEXT)                 \
    X(OP_WORD_BOX,             "word-box",             "dW", FLOW_NEXT)                 \
    X(OP_WORD_MOVE,            "word-move",            "wW", FLOW_NEXT)                 \
    X(OP_WORD_ADD,             "word+",                "wWW", FLOW_NEXT)                \
    X(OP_WORD_SUB,             "word-",                "wWW", FLOW_NEXT)                \
    X(OP_WORD_MUL,             "word*",                "wWW", FLOW_NEXT)                \
    X(OP_WORD_AND,             "word-and",             "wWW", FLOW_NEXT)                \
    X(OP_WORD_OR,              "word-or",              "wWW", FLOW_NEXT)                \
    X(OP_WORD_XOR,             "word-xor",             "wWW", FLOW_NEXT)                \
    X(OP_WORD_SHL,             "word-shl",             "wWW", FLOW_NEXT)                \
    X(OP_WORD_SHR,             "word-shr",             "wWW", FLOW_NEXT)                \
    X(OP_WORD_SAR,             "word-sar",             "wWW", FLOW_NEXT)                \
    X(OP_WORD_ROTL,            "word-rotl",            "wWW", FLOW_NEXT)                \
    X(OP_WORD_ROTR,            "word-rotr",            "wWW", FLOW_NEXT)                \
    X(OP_WORD_UNLESS_LT,       "word-unless<",         "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_GT,       "word-unless>",         "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_LE,       "word-unless<=",        "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_GE,       "word-unless>=",        "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_EQ,       "word-unless=",         "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_ULT,      "word-unless-u<",       "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_UGT,      "word-unless-u>",       "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_ULE,      "word-unless-u<=",      "WWl", FLOW_SPLIT)               \
    X(OP_WORD_UNLESS_UGE,      "word-unless-u>=",      "WWl", FLOW_SPLIT)               \
    X(OP_WORD_LOAD8,           "word-load8",           "woW", FLOW_NEXT)                \
    X(OP_WORD_LOAD16,          "word-load16",          "woW", FLOW_NEXT)                \
    X(OP_WORD_LOAD32,          "word-load32",          "woW", FLOW_NEXT)                \
    X(OP_WORD_LOAD_S32,        "word-load-s32",        "woW", FLOW_NEXT)                \
    X(OP_WORD_LOAD64,          "word-load64",          "woW", FLOW_NEXT)                \
    X(OP_WORD_STORE8,          "word-store8",          "oWW", FLOW_NEXT)                \
    X(OP_WORD_STORE16,         "word-store16",         "oWW", FLOW_NEXT)                \
    X(OP_WORD_STORE32,         "word-store32",         "oWW", FLOW_NEXT)                \
    X(OP_WORD_STORE64,         "word-store64",         "oWW", FLOW_NEXT)                \
    X(OP_FIX_ADD,              "fix+",                 "wWW", FLOW_NEXT)                \
    X(OP_FIX_SUB,              "fix-",                 "wWW", FLOW_NEXT)                \
    X(OP_FIX_MUL,              "fix*",                 "wWW", FLOW_NEXT)                \
    X(OP_FLOAT_CALL1,          "float-call1",          "rfr", FLOW_NEXT)                \
    X(OP_FLOAT_CALL2,          "float-call2",          "rfrr", FLOW_NEXT)               \
    X(OP_FLOAT_CALL3,          "float-call3",          "rfrrr", FLOW_NEXT)              \
    X(OP_FLOAT_DIVIDE,         "float-divide",         "rrr", FLOW_NEXT)                \
    X(OP_FLOAT_LOAD_INDEX,     "float-load-index",     "roW", FLOW_NEXT)                \
    X(OP_FLOAT_STORE_INDEX,    "float-store-index",    "oWr", FLOW_NEXT)                \
    X(OP_FIX_STORE8,           "fix-store8",           "oWW", FLOW_NEXT)                \
    X(OP_FIX_STORE16,          "fix-store16",          "oWW", FLOW_NEXT)                \
    X(OP_FIX_STORE32,          "fix-store32",          "oWW", FLOW_NEXT)                \
    X(OP_FIX_STORE_S32,        "fix-store-s32",        "oWW", FLOW_NEXT)                \
    X(OP_FIX_FROM_FLOAT,       "fix-from-float",       "wr", FLOW_NEXT)                 \
    X(OP_WORD_LOAD_INDEX,      "word-load-index",      "woW", FLOW_NEXT)                \
    X(OP_WORD_STORE_INDEX,     "word-store-index",     "oWW", FLOW_NEXT)                \
    X(OP_FIX_SHL,              "fix-shl",              "wWW", FLOW_NEXT)                \
    X(OP_FIX_SAR,              "fix-sar",              "wWW", FLOW_NEXT)                \
    X(OP_FIX_CLZ,              "fix-clz",              "wW", FLOW_NEXT)                 \
    X(OP_FIX_CTZ,              "fix-ctz",              "wW", FLOW_NEXT)                 \
    X(OP_FIX_POPCOUNT,         "fix-popcount",         "wW", FLOW_NEXT)                 \
    X(OP_VEC_LOAD,             "vec-load",             "voW", FLOW_NEXT)                \
    X(OP_VEC_STORE,            "vec-store",            "oWV", FLOW_NEXT)                \
    X(OP_VEC_SPLAT,            "vec-splat",            "vW", FLOW_NEXT)                 \
    X(OP_VEC_MOVE,             "vec-move",             "vV", FLOW_NEXT)                 \
    X(OP_VEC_EQ,               "vec=",                 "vVV", FLOW_NEXT)                \
    X(OP_VEC_AND,              "vec-and",              "vVV", FLOW_NEXT)                \
    X(OP_VEC_OR,               "vec-or",               "vVV", FLOW_NEXT)                \
    X(OP_VEC_XOR,              "vec-xor",              "vVV", FLOW_NEXT)                \
    X(OP_VEC_MASK,             "vec-mask",             "wV", FLOW_NEXT)                 \
    X(OP_WORD_CTZ,             "word-ctz",             "wW", FLOW_NEXT)                 \
    X(OP_WORD_CLZ,             "word-clz",             "wW", FLOW_NEXT)                 \
    X(OP_VEC_SHR,              "vec-shr",              "vVW", FLOW_NEXT)                \
    X(OP_VEC_LOOKUP,           "vec-lookup",           "vVV", FLOW_NEXT)                \
    X(OP_VEC_MAX,              "vec-max",              "vVV", FLOW_NEXT)                \
    X(OP_VEC_MIN,              "vec-min",              "vVV", FLOW_NEXT)                \
    X(OP_VEC_ADD,              "vec+",                 "vVV", FLOW_NEXT)                \
    X(OP_VEC_SUB,              "vec-",                 "vVV", FLOW_NEXT)                \
    X(OP_VEC_ANDNOT,           "vec-andnot",           "vVV", FLOW_NEXT)                \
    X(OP_FIX_BSWAP32,          "fix-bswap32",          "wW", FLOW_NEXT)

enum {
#define SJ_OP_ENUM(op, name, roles, flow) op,
    SJ_OPCODES(SJ_OP_ENUM)
#undef SJ_OP_ENUM
    OP_COUNT
};

/* Local successors for liveness. A target is always the last fixed operand.
   Include the catch edge of each handler push as well as ordinary branches. */
enum { FLOW_STOP = 0, FLOW_NEXT = 1, FLOW_JUMP = 2, FLOW_SPLIT = FLOW_NEXT | FLOW_JUMP };

typedef struct {
    uint8_t fixed, flow;
    char roles[6];
} OpInfo;

extern const OpInfo op_info[OP_COUNT];

static inline bool pushes_handler(unsigned op)
{
    return op >= OP_PUSH_HANDLER && op <= OP_PUSH_CLEANUP_HANDLER;
}

static inline bool is_call(unsigned op)
{
    return op >= OP_CALL && op <= OP_TAIL_CALL_VALUE;
}

/* After the optional destination comes the window. The next word
   names a cell (f) or sealed slot (F), or is the count itself (n)
   when the procedure is in slot window + 1. The count is always last. */
typedef struct {
    uint32_t window, target, count;
    char kind;
} CallSite;

static inline CallSite call_at(const uint32_t *p)
{
    const OpInfo *info = &op_info[*p];
    unsigned a = 1 + (info->flow == FLOW_NEXT);
    return (CallSite){p[a], p[a + 1], p[info->fixed], info->roles[a]};
}

/* Named calls only. The open cell can change, a sealed slot binds once. */
static inline V *call_binding(VM *vm, CallSite site)
{
    return site.kind == 'F' ? ra_at(&vm->program->consts, site.target) : cell_function(vm, site.target);
}

/* In these instructions p[3] counts the operands starting at p[4]. */
static inline bool counted_operands(unsigned op)
{
    return op == OP_CLOSURE || op == OP_PRIM;
}

/* The length in words of the encoded instruction at p. */
static inline size_t insn_length(const uint32_t *p)
{
    if (counted_operands(p[0]))
        return 4 + p[3];
    return 1 + op_info[p[0]].fixed;
}

/* Size the per-definition tables before removing any inline markers. */
typedef struct {
    size_t labels, pushes, marks;
} CodeShape;

static inline CodeShape code_shape(const uint32_t *words, size_t length)
{
    CodeShape shape = {0};
    for (size_t i = 0; i < length; i += insn_length(words + i)) {
        if ((words[i] == OP_LABEL || words[i] == OP_LOOP) && words[i + 1] >= shape.labels)
            shape.labels = (size_t)words[i + 1] + 1;
        shape.pushes += pushes_handler(words[i]);
        shape.marks += words[i] == OP_INLINE;
    }
    return shape;
}

/* The registers of code written by hand (docs/bytecode.md). */
#define FLOAT_REGISTERS 64
#define WORD_REGISTERS 16
#define VECTOR_REGISTERS 16

static inline const char *raw_kinds(unsigned op)
{
    return op >= OP_LOOP ? op_info[op].roles : NULL;
}

/* An operand of prim, jump-if-false or return is a slot, or a constant of
   the code object with this bit set (docs/bytecode.md). */
#define OPERAND_CONST 0x80000000u

/* Code objects keep their words packed: each rotated left by one, so that
   OPERAND_CONST becomes bit 0 and constant operands stay small, then written
   seven bits at a time, low first, with the top bit set on all but the last
   byte. Nearly every word takes one byte. out needs 5 bytes per word. */
static inline size_t bytecode_pack(const uint32_t *w, size_t n, uint8_t *out)
{
    size_t k = 0;
    for (size_t i = 0; i < n; i++) {
        uint32_t x = w[i] << 1 | w[i] >> 31;
        for (; x >= 0x80; x >>= 7)
            out[k++] = (uint8_t)(x | 0x80);
        out[k++] = (uint8_t)x;
    }
    return k;
}

/* The words of n packed bytes, at most n of them. */
static inline size_t bytecode_unpack(const uint8_t *in, size_t n, uint32_t *w)
{
    size_t k = 0;
    for (size_t i = 0; i < n;) {
        uint32_t x = 0;
        for (unsigned shift = 0; i < n; shift += 7) {
            uint8_t b = in[i++];
            x |= (uint32_t)(b & 0x7f) << shift;
            if (!(b & 0x80))
                break;
        }
        w[k++] = x >> 1 | x << 31;
    }
    return k;
}

/* Primitive numbers are part of the image format. Keep this order. */
enum Prim {
    P_ADD, P_SUB, P_MUL, P_DIV, P_LT, P_GT, P_LE, P_GE, P_EQ, P_NUMBERP,
    P_CONS, P_HD, P_TL, P_CONSP, P_CN, P_POS, P_TLSTR, P_STR, P_STRINGP,
    P_N_STRING, P_STRING_N, P_INTERN, P_ABSVECTOR, P_ABSVECTORP,
    P_GET_ADDRESS, P_SET_ADDRESS, P_SET, P_VALUE, P_SIMPLE_ERROR,
    P_ERROR_TO_STRING, P_EVAL_KL, P_GET_TIME, P_OPEN, P_CLOSE, P_READ_BYTE,
    P_WRITE_BYTE, P_CHAR_STREAMP, P_READ_UNIT_STRING, P_WRITE_STRING,
    P_INSTALL, /* port primitive behind eval-kl */
    P_FIXNUMP, /* shen-jit.fixnum?: an immediate integer */
    P_SYMBOLP, /* shen-jit.symbol?: exactly the symbol objects */
    P_HASH,    /* shen-jit.hash: the hash override */
    P_EXIT,    /* shen-jit.exit: ends the process with a status */
    P_SYMBOL_KIND, /* shen-jit.symbol-kind: the kernel's symbol? and variable? */
    P_FILLED_VECTOR, /* shen-jit.filled-vector: an absvector filled with a value */
    P_DICT_FIND, P_DICT_PUT, P_DICT_REMOVE, P_DICT_ENTRIES, /* native dictionaries */
    P_TAGGEDP, /* shen-jit.tagged?: an absvector whose element 0 is a given symbol */
    P_SEALEDP, /* shen-jit.sealed?: whether calls to a name may be sealed */
    P_SEALING, /* shen-jit.sealing: turns sealing of new definitions on or off, or unseals a name */
    P_INLINE_BODY, /* shen-jit.inline-body: (Params Body) of a small definition, or [] */
    P_VECTORP, /* shen-jit.vector?: the kernel's vector?, without its trap-error */
    P_ABSVECTOR3, /* shen-jit.absvector3: a new absvector of three given values */
    P_QUIETP, /* shen-jit.quiet?: whether the innermost handler ignores errors */
    P_MARK_TOPLEVEL, /* shen-jit.mark-toplevel: the innermost handler is the REPL's */
    P_TRACE_TEXT, /* shen-jit.trace-text: the last captured backtrace, as text */
    P_BACKTRACE, /* shen-jit.backtrace: the frames on the stack now */
    P_READ_FILE, /* shen-jit.read-file: a whole file, as bytes or a string */
    P_INTEGERP, /* shen-jit.integer?: the port's integer? */
    P_APPEND, /* shen-jit.append: the port's append */
    P_ARITYP, /* shen-jit.arity?: whether a name's function is a closure of an arity */
    P_INLINEDP, /* shen-jit.inlined?: whether a name's definition has a given inline body */
    P_SAVE_EXECUTABLE, /* shen-jit.save-executable: writes a binary and exits */
    /* Byte buffers (docs/bytecode.md). */
    P_BYTES, P_BYTESP, P_BYTES_LENGTH,
    P_U8, P_U16, P_U32, P_SET_U8, P_SET_U16, P_SET_U32, /* in this order */
    P_S32, P_S64, P_F32, P_F64, P_SET_S32, P_SET_S64, P_SET_F32, P_SET_F64,
    P_STRING_BYTES, P_BYTES_STRING, P_COPY_BYTES,
    /* Bit operations on fixnums (docs/bytecode.md). */
    P_BIT_AND, P_BIT_OR, P_BIT_XOR, P_BIT_NOT, P_SHIFT_LEFT, P_SHIFT_RIGHT,
    P_ROTATE32, P_BSWAP32, P_POPCOUNT, P_CLZ, P_CTZ,
    P_DECIMAL, /* shen-jit.decimal: a literal past the fixnum range, for the reader */
    /* Prolog variables as immediate values (docs/bytecode.md). */
    P_PVAR, P_PVARP, P_PVAR_OFFSET, P_DEREF, P_SAMEP, P_NEWPV, P_GC,
    /* C functions and pointers (ffi.c), in this order. */
    P_FOREIGN, /* shen-jit.foreign: makes a name a C function */
    P_POINTERP, P_POINTER_KIND, P_POINTER_ADDRESS, P_BYTES_POINTER, P_POINTER_STRING, P_POINTER_BYTES,
    P_ERRNO, P_C_ERRNO, P_POINTER_KILL, P_POINTER_SIZED, P_SET_POINTER,
    P_POINTER_GUARD, P_POINTER_OWNER, P_POINTERS_DEAD, P_POINTER_READ_ONLY,
    P_COLLECT, /* shen-jit.collect */
    P_WRITE_BYTES, /* shen-jit.write-bytes: a range of a buffer to a stream, at once */
    /* Arities, which are program, and calls by name, for fn (docs/design.md, "The builder and isolates"). */
    P_ARITY,     /* shen-jit.arity: a name's arity, or -1 */
    P_SET_ARITY, /* shen-jit.set-arity: records a name's arity, -1 for none; the builder's alone */
    P_FUNCTION,  /* shen-jit.function: the procedure a name has now, inline (jit.c) */
    P_APPLY,     /* shen-jit.apply: calls a name's procedure, or a procedure, with a list */
    P_ISOLATE,   /* shen-jit.isolate: spawning, channels, monitors and kill (isolate.c) */
    P_FLOAT,     /* shen-jit.float: a number as a float, which the lowerer reads into a float register */
    P_SQRT,      /* shen-jit.sqrt: a number's square root, a float; float-sqrt in a float register */
    P_QUOTIENT, P_REMAINDER, /* shen-jit.quotient and remainder: of two fixnums, truncating */
    P_WORD_OP,   /* shen-jit.word-op: 64-bit words, boxed as 8 bytes (lib/word.shen) */
    P_TRUNCATE,  /* shen-jit.truncate: a number truncated to a fixnum; fix-from-float in registers */
    P_STRUCT_REF, /* shen-jit.struct-ref: a struct's field, the struct tested once for a slot (jit.c) */
    P_XXH64,     /* shen-jit.xxh64: the XXH64 of consecutive keys, stored as 8 bytes each */
    P_SAVE_CLOSED, /* shen-jit.save-closed: an executable of what a program can reach (closed.c) */
    P_PRINTER,   /* shen-jit.printer: the function that prints vectors with a tag, for closed programs */
    P_RESERVE_PVARS, P_GC_PVARS, /* contiguous Prolog variable offsets and their cleanup */
    P_TRIM_HEAP, /* shen-jit.trim-heap */
    P_TRACK, P_TRACK_BODY, P_TRACK_DEPTH, P_TRACK_EXIT,
    P_TRACE_THROUGH, P_TRACE_RESTORE, /* shen-jit.finally's handler lets a backtrace through (prims.c) */
    P_INTERRUPTP, P_INTERRUPT_ID, P_RETHROW_WITH, /* classify and propagate exceptions */
    P_ABSVECTOR_LENGTH, /* number of elements, including slot 0 */
    /* Only the lowerer emits these. The native checker refuses unchecked
       field reads (docs/bytecode.md). A dynamic index uses <-address. */
    PRIM_RAISE_COND, PRIM_FIELD,
    P_COUNT
};

typedef struct {
    const char *name;
    unsigned arity;
} Primitive;

extern const Primitive primitive_table[];

bool sj_equal_at(V a, V b, unsigned depth);
/* Keep the ordinary entry in the caller: no extra out-of-line wrapper before
   the recursive comparator. Depth belongs to this call, not the OS thread. */
static inline bool sj_equal(V a, V b) { return sj_equal_at(a, b, 0); }
uint64_t sj_hash(V v);
enum { DICT_TAG = 1, DICT_COUNT = 2, DICT_BUCKETS = 3, DICT_FIELDS = 3 };
V *sj_dict_buckets(V dictionary, size_t *count);
V sj_dict_find(VM *vm);
V sj_dict_put(VM *vm);
V sj_dict_remove(VM *vm);
V sj_dict_entries(VM *vm);
V sj_printer(VM *vm, V tag);
V sj_primitive(VM *vm, size_t index);
bool sj_init_host(VM *vm);
bool sj_set_host_global(VM *vm, const char *name, V value);

#endif
