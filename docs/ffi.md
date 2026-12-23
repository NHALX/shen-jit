# Calling C

There are two ways to call C from Shen/JIT, kept apart:

- **Plain C,** any existing library, is declared in Shen with `define-foreign`, and needs no compiler.
- **C written for Shen** takes and returns Shen values and can call Shen, with [`include/shen.h`](../include/shen.h), and is
  declared with `define-foreign-procedure`.

Both are in `lib/ffi.shen`, which stays out of the image and has to be loaded before the code that uses it, under `(tc -)`:

```sh
shen-jit eval -m ffi -l program.shen
```

`lib/sqlite.shen`, `lib/socket.shen` and `lib/bignum.shen` are written over it in Shen alone, and show what it covers. **None of this is stable until 1.0:**
it may change before then. `SHEN_API_VERSION` numbers the layout of the table of functions that the C API calls
through: a function renamed in its slot, as `shen_make_real` became `shen_make_float`, keeps the layout and its
number, and adapters built before still work. An adapter that writes `SHEN_ADAPTER` is refused where it was built
against another (see [C written for Shen](#c-written-for-shen)).

## Calling Shen from C

On macOS or Linux, build the dynamic library and a separate kernel image. Run `make deps`
first in a fresh checkout. These commands save an image with a two-argument function,
compile [a C host](../example-apps/call-shen.c), and print `42`.

```sh
make shared all
build/shen-jit --save build/math.img eval -e '(define multiply X Y -> (* X Y))'
cc -std=c11 -Iinclude example-apps/call-shen.c -Lbuild -lshen-jit -Wl,-rpath,"$PWD/build" -o build/call-shen
build/call-shen build/math.img
```

The library is `build/libshen-jit.dylib` on macOS or `build/libshen-jit.so` on Linux.
It contains no image. Pass the path to `build/shen-jit.img` or an image saved by the
matching executable. Rebuild saved images when the runtime build ID changes. The image
is read when the VM opens. Different VMs can use different images.

Include [shen-jit.h](../include/shen-jit.h) and link as above, or use
[`dlopen` and `dlsym`](../tests/test_shared.c) to resolve the exported functions.

| Function | What it does |
| --- | --- |
| `shen_jit_open(path)` | Returns a fresh `shen_vm *` or `NULL` on failure. Check `(*vm)->version == SHEN_API_VERSION` before using the value API. |
| `shen_jit_call(vm, name, n, args)` | Calls the current definition directly by its exact name with an array of `shen_value` arguments. Pass `0, NULL` for no arguments. |
| `shen_jit_eval(vm, source)` | Evaluates a NUL-terminated string of Shen forms and returns the last value. Definitions persist in this VM. |
| `shen_jit_enable_interrupts(vm)` | Enables interrupt checks for this VM until close. Call on the opening thread while idle. May collect. |
| `shen_jit_raise_keyboard_interrupt(vm)` | Requests Ctrl-C (ID 1). Safe in a signal handler. |
| `shen_jit_raise_interrupt(vm, id)` | Requests a nonzero 32-bit interrupt ID. Safe in a signal handler. |
| `shen_jit_interrupt_id(vm)` | After `SHEN_ERROR` returns the interrupt ID, or 0 for an ordinary error. |
| `shen_jit_close(vm)` | Closes the VM's file streams and frees its heap and native code. Close each VM before unloading the library. |

Calls and evaluations return a `shen_value`. On `SHEN_ERROR`, read `shen_exception_message(vm)`
before the next call. The VM remains usable. The helpers from [shen.h](../include/shen.h)
work through the VM's function table. For example, `shen_make_fixnum(6)` makes an argument
and `shen_fixnum(result)` reads a result after `shen_is_fixnum(result)` succeeds.

The collector can move values. When a value must survive a call that can allocate,
use `shen_root(vm, &value)` on the actual variable or argument slot, then
`shen_unroot(vm, 1)` before that variable goes out of scope. The host must pop its own
roots. Values belong to one VM and expire when it closes.

Use a VM on its opening thread except for the two interrupt request functions. Module search uses `SHEN_JIT_PATH`, then the library's
`lib/` and `../lib/` directories. Shen I/O uses the host's standard streams. The host
retains its signal handlers. Requests to exit, save an executable or start a detached
isolate raise a Shen error. Use trusted images and code. Native calls, invalid C API use
and fatal runtime errors can affect the entire process.

### Interrupting a computation from C

For hosts using the earlier `shen_jit_interrupt` entry point, replace it with
`shen_jit_raise_keyboard_interrupt` and relink. Rebuild any saved images with
the matching executable. The library still loads the image separately.

**Interrupts are off by default in the shared library.** Call
`shen_jit_enable_interrupts(vm)` on the thread that opened the VM while it is
idle, ideally just after opening the image. The host owns SIGINT. The standalone
REPL enables checks and installs its own SIGINT handler automatically.

```c
shen_vm *vm = shen_jit_open("build/shen-jit.img");
if (!vm || (*vm)->version != SHEN_API_VERSION) {
    shen_jit_close(vm);
    return 1;
}
shen_jit_enable_interrupts(vm);
```

Checks stay enabled until close. Repeated calls, a null VM and calls from
inside a running Shen callback have no effect. Enabling after compilation can
trigger collection and invalidate compiled code. Root live values, including
cached procedures, first. The JIT recompiles functions on their next call.

**Choose the interrupt ID in C.** Use `shen_jit_raise_keyboard_interrupt(vm)`
for Ctrl-C, equivalent to `shen_jit_raise_interrupt(vm, 1)`. For a timeout or
another application event use `shen_jit_raise_interrupt(vm, id)` with a
`uint32_t` ID from 2 through `UINT32_MAX`. ID 0 is ignored. The first pending
ID wins. A second request while one is pending has no effect. Requests on
disabled or null VMs are ignored. A request made between calls does not
cancel the next call.

The VM delivers a request at a loop or frame check, while waiting for standard
input or a channel, or before returning a successful result to C. A blocking
foreign call can delay delivery. A handled interrupt can return a normal value.
If an interrupt escapes to C, `shen_jit_call`, `shen_jit_eval` or `shen_call`
returns `SHEN_ERROR`. Call `shen_jit_interrupt_id(vm)` before the next call.
It returns the interrupt ID, or 0 for an ordinary error, even one with the
message `"interrupted"`. The VM remains usable. Completed side effects remain
in place.

#### Catching an interrupt in KLambda

The same exception object and handler stack serve both paths. The innermost
matching handler runs. A handler receives the exception as its single argument,
and its return value becomes the result of the trap. These forms take a body
expression directly. The handler expression is evaluated only on a match.

| KLambda form | What it handles |
| --- | --- |
| `(trap-error Body Handler)` | Ordinary errors only |
| `(shen-jit.trap-interrupt Body Handler)` | Interrupts only |
| `(shen-jit.trap-all Body Handler)` | Either |

This KLambda function returns 42 for Ctrl-C. Other interrupts pass to the
next matching handler, retaining the same exception and ID. Ordinary errors
from `work` bypass this handler.

```lisp
(defun run-job (X)
  (shen-jit.trap-interrupt
    (work X)
    (lambda E
      (if (= (shen-jit.interrupt-id E) 1)
          42
          (shen-jit.rethrow E)))))
```

Use `(shen-jit.interrupt? E)` to classify an exception in a catch-all handler.
`(shen-jit.interrupt-id E)` returns 0 for an ordinary exception. Rebuilding an
exception with `simple-error` loses the ID. The REPL catches any interrupt
that escapes the current input and returns to its prompt.

For cleanup use `(shen-jit.finally (freeze Body) (freeze Cleanup))`.
`shen-jit.on-error` runs its cleanup only when the body raises an error or
an interrupt. Both defer new interrupts through nested cleanup. On a normal
exit the outermost cleanup delivers a pending interrupt. If an exception is
already unwinding, it propagates first and a pending interrupt can be delivered
at the next check. If cleanup also raises, the original cause and ID survive
and its message includes the cleanup failure. Keep cleanup bounded since a
blocked cleanup can defer Ctrl-C indefinitely.

#### Installing the signal handler

The two raise functions are the only Shen/JIT calls safe from a signal handler
or another thread. They use lock-free operations. Enable checks, resolve the
symbols and arrange VM lifetime outside the handler. A single-threaded POSIX
host can use the following handler.

```c
#include "shen-jit.h"
#include <signal.h>
#include <stdatomic.h>

_Static_assert(ATOMIC_POINTER_LOCK_FREE == 2, "the handler needs lock-free pointers");
static _Atomic(shen_vm *) active;

static void on_sigint(int sig)
{
    (void)sig;
    shen_jit_raise_keyboard_interrupt(atomic_load_explicit(&active, memory_order_relaxed));
}
```

When linking directly, call `shen_jit_raise_keyboard_interrupt(NULL)` once
before installing this handler to resolve lazy binding. If a handler uses
the generic function, resolve it too with `shen_jit_raise_interrupt(NULL, 1)`.
With `dlopen` use `RTLD_NOW` and save the results of `dlsym` in advance.
Install the handler with `sigaction`, set `atomic_store(&active, vm)` before
entering Shen and clear it with `atomic_store(&active, NULL)` on return.
Restore the previous handler before closing the VM. In a multithreaded
host ensure that no handler or other thread can still use the VM or library
when you close or unload it.

Run [the complete C host](../example-apps/ctrl-c.c) twice and press Ctrl-C
once per run. The first run handles the interrupt in C. The second handles
it in Shen and returns 42. Both runs check that the VM can be called again.

```sh
cc -std=c11 -Iinclude example-apps/ctrl-c.c -Lbuild -lshen-jit -Wl,-rpath,"$PWD/build" -o build/ctrl-c
build/ctrl-c build/shen-jit.img
build/ctrl-c build/shen-jit.img --trap
```

For timings of the original checks see the [interrupt benchmarks](performance.md#interrupt-checks-in-the-shared-library).

## Plain C

```shen
(shen-jit.library libm ["libm.so.6" "libm.dylib" "ucrtbase.dll"])
(define-foreign c-cos libm "cos" (double) --> double)

(c-cos 0)    \\ 1.0
```

A library is named once, by a symbol, with the file names to try in order. `[]` means the executable and what it links, which on Windows
reaches nothing, as the executable is static. The library is opened at the first call of one of its functions. When no
name opens as written, from the current directory or the system's search, each that is not absolute is tried again from
the executable's directory, so a built program finds a library shipped beside it, or in its `lib/`, wherever it runs. A definition's C name and types are expressions, which lets one definition suit each system:
`lib/socket.shen` has `(socket.type)`, which is `int64` on Windows and `int32` elsewhere.

| Type | As an argument | As a result |
| --- | --- | --- |
| `int64` | a fixnum | raises if it does not fit 62 bits |
| `int32`, `uint32` | a fixnum in range | the low 32 bits, sign- or zero-extended |
| `double` | a float or a fixnum | a new float |
| `string` | copied to a NUL-terminated buffer for the call; a NUL inside raises | copied into a new string; NULL is `[]` |
| `pointer` | a pointer of any kind, or `[]` for NULL | a pointer of kind `pointer`; NULL is `[]` |
| `bytes` | the address of a byte buffer, for the call; C must not write into a shared one (`isolate.share`) | not allowed |
| `bool` | `true` or `false`, as 1 or 0 | the **low byte** alone, all a C `bool` defines |
| `void` | not allowed | `[]` |

A function returning C's `int` leaves the upper half of the result register undefined, so it must be declared `int32`. There is deliberately no
type called `int` or `long`, since `long` is 32 bits on Windows and 64 elsewhere.

**Flags** follow the result:

- **`blocking`** marks a call that may wait. It changes nothing now: nothing else uses an isolate's heap while it waits, so its
  arguments are passed as for any call.
- **`(varargs N)`** marks a variadic function with N fixed arguments, from 1 to 3, all integers. It is needed: Apple's arm64 passes variable arguments
  differently from fixed ones. `fcntl` is one.

**Limits:** at most 6 arguments that are not doubles, and at most 8 that are. No structs by value, and no `float`. A wrapper in C costs a few lines.

A system function cannot be redefined this way, and a library must be named with `shen-jit.library` before it is used.

**Finding functions:** at the first call, so a saved program finds them again in its own process. A function that cannot be found raises
`foreign: cannot find cos in libm`, and a static Linux build raises `foreign: this static build cannot load libraries`.

**Errors:** `(shen-jit.errno)` is what the last call declared with `define-foreign` on this thread left in `errno`, or on Windows in `GetLastError`, which is also
`WSAGetLastError`, and there `(shen-jit.c-errno)` is the C library's. Both are saved straight after the call.

**Functions of doubles:** one of one to three `double`s giving a `double`, neither `blocking` nor variadic, as most
of libm is, is called by a [typed program](modules.md#typed-programs) with its arguments and result in the machine's
floating-point registers, where the program keeps its floats: a direct call, with no conversion and no allocation.
Such a call does not save `errno` for `shen-jit.errno`, and the function must not call back into Shen, as through a
`shen_vm` kept from another call, since the program's frame is not published to it.

### Pointers

A pointer's kind is a symbol used when reading the pointer and printing messages.

| Function | What it does |
| --- | --- |
| `(shen-jit.pointer? X)` | Whether X is a pointer |
| `(shen-jit.pointer-kind P)`, `(shen-jit.pointer-address P)` | Its kind, and its address as a fixnum |
| `(shen-jit.bytes->pointer B I Kind)` | The pointer at offset I in a buffer, for out-parameters; `[]` if NULL |
| `(shen-jit.pointer->string P)` | Copies the NUL-terminated string it points to |
| `(shen-jit.pointer->bytes P I N)` | Copies N bytes from offset I. Unchecked by nature |
| `(shen-jit.pointer-kill P)` | For a library, once C has freed what P points to: P then raises when given to C or read |
| `(shen-jit.pointer-sized P N)` | A new pointer to the same address and of the same kind, whose N bytes can be read and written in place, and which keeps P alive |
| `(shen-jit.pointer! B I P)` | Stores a pointer's address at offset I, or NULL for `[]`, and returns B |
| `(shen-jit.pointer-read-only P)` | A new pointer to the same memory, which keeps P alive, and raises when stored to, as any copy of it does |
| `(shen-jit.pointer-guard P V)` | A new pointer like P, with the same length, whose V is handed back once nothing reaches it: see below |
| `(shen-jit.pointer-owner P)` | The pointer that P was sized or made read only from, the V it was guarded with, or `[]` |
| `(shen-jit.pointers-dead)` | The values of the guarded pointers that have died since it was last called, as a list |
| `(shen-jit.collect)` | Collects now |
| `(shen-jit.trim-heap)` | Collects now and asks the OS to reclaim unused heap and guest stack pages in this isolate |

`=` compares kind, address and whether it is read only, and a pointer prints as `#<pointer sqlite3 0x...>`. One saved in an image loads dead.

**Memory outside the heap** is a pointer with a length. Pointers come from C with none, which refuses any read. `shen-jit.pointer-sized` states one, and then
what works on a byte buffer works on the pointer, checked against that length: `shen-jit.u8` to `u32`, `s32`, `s64`, `f32`, `f64`, their stores, `bytes-length`,
`copy-bytes`, `bytes->string`, `bytes->pointer` and `pointer!` ([bytecode.md](bytecode.md), "Byte buffers and bit operations").

```shen
\\ struct point { double x, y; int32_t id; };   /* 24 bytes */
(define-foreign make-points mine "make_points" (int32) --> pointer)
(define-foreign free-points mine "free_points" (pointer) --> void)

(let P (make-points 1000)
     M (shen-jit.pointer-sized P 24000)
  (do (shen-jit.f64! M 72 1.5)                                     \\ x of point 3
      (output "~A ~A~%" (shen-jit.f64 M 72) (shen-jit.s32 M 88))   \\ and its id
      (shen-jit.pointer-kill M)
      (free-points P)))
```

- **It stays where it is,** so C may keep the address, and a `blocking` call passes it as a `pointer` with no copy. The collector neither copies nor scans it.
- **The length is trusted.** It is the one thing not checked, and a wrong one, or memory C has freed, can crash. Kill a pointer once its memory is gone: address and length become
  0, so the ordinary bounds check refuses it.
- **Each sized pointer stands alone.** Killing one kills no other, nor the pointer it came from. It does keep that pointer reachable, which matters if that one is guarded.
- **Nothing frees it for you.** `lib/memory.shen` has `(memory.alloc N)`, which gives N zero bytes, and `(memory.free M)`, over `calloc` and `free`. A saved image holds such a pointer dead, and the
  memory itself is not saved: a byte buffer is what lasts in an image.

`lib/mmap.shen` maps files the same way, on each system: `(mmap.read Path)`, `(mmap.read-write Path)`, `(mmap.create Path N)` and `(mmap.close M)`, over `mmap` and `lseek`, or `CreateFileMappingA` and
`MapViewOfFile`. `mmap.create` takes a positive integer size, and refuses anything else before it touches the file; `mmap.close`
raises if the system cannot unmap, and the pointer then stays as it was. What `mmap.read` gives is read only, so a store raises instead of ending the process; an access past the end of a file that something has since made shorter does end it, as no check can catch that. C can still write through a read-only pointer given to it, which ends the process too.

**Guarded pointers** let Shen release such memory once nothing uses it. `(shen-jit.pointer-guard P V)` makes a copy of P, the guarded pointer, and holds V strongly. Once nothing else reaches the guarded pointer, a
collection puts V on the list that `(shen-jit.pointers-dead)` gives, and Shen does the rest: nothing runs during a collection, and whatever releases the memory can be any Shen function.
`lib/handle.shen` does it in Shen alone, as `(handle.wrap M Release)`, `(handle.close H)` and `(handle.sweep)`, and counts what handles hold to bring a collection, since memory outside the heap brings none by itself.

- **V must not refer to the guarded pointer,** or it stays reached. V may refer to another guarded pointer, which then outlives this one, so what uses another is released first.
- **As an isolate ends,** its guarded pointers die with it: `(shen-jit.at-guards-dead F)` registers `F`, a function of no arguments, which the isolate then calls each time a collection has put values on the list, in rounds, as collections order them. What its globals still hold is not released, as at a program's end. `lib/handle.shen` registers `handle.sweep` so.
- **It says nothing of when.** It needs a collection to be seen at all, and a frame can hold, in a slot it has not written yet, what an earlier frame left there, so a pointer may outlast its last use.
- **A call keeps its arguments.** A guarded pointer given to C stays reached until the call returns, even a `blocking` one. C that keeps the address after that must keep the pointer too.
- **A saved image holds it dead,** with no owner and no guard, and its value is never handed back.

**Typed code:** a declaration whose types are all plain Shen types, and whose result cannot be NULL, also emits a `declare`, with `int64`, `int32`,
`uint32` and `double` as `number`, `bool` as `boolean`, and `string` for an argument. Others leave the declaring to the program, under `(tc -)`, since
`declare` does not typecheck under `(tc +)`, and so does `define-foreign-procedure`, which never emits one. A function defined again
loses the type of its earlier definition when the new one does not emit one.

## C written for Shen

Declare a procedure with its arity, up to 8. In C, `args` is an array already rooted.

```shen
(shen-jit.library mine ["./libmine.so" "./libmine.dylib" "mine.dll"])
(define-foreign-procedure on-each mine "on_each" 2 no-lookup)

(on-each [1 2 3] (/. X (output "~A~%" X)))
```

```c
#include "shen.h"

SHEN_ADAPTER

/* Calls args[1] on each element of args[0]; an error in the callback propagates. */
SHEN_EXPORT shen_value on_each(shen_vm *vm, shen_value *args)
{
    shen_value l = args[0];
    shen_root(vm, &l);                     /* args[] is rooted already; l is not */
    while (shen_is_pair(vm, l)) {
        shen_value x = shen_head(vm, l);
        if (shen_call(vm, args[1], 1, &x) == SHEN_ERROR)
            return SHEN_ERROR;
        l = shen_tail(vm, l);
    }
    return SHEN_TRUE;
}
```

```sh
cc -shared -fPIC -I include -o libmine.so mine.c
```

The optional `no-lookup` tells a [closed build](modules.md#closed-builds) that the procedure
and the code it calls need no Shen functions or globals by name. The example calls a closure
passed as an argument, so the builder can follow it. The declaration applies only to this
binding. It leaves the C calling convention and the adapter files unchanged.

The builder trusts this promise. Leave it off if the adapter uses `shen_function` or
`shen_global` to find names at run time. Otherwise a closed executable may omit a name that
the adapter needs. Without the promise, the builder requires an explicit `--keep` for the
procedure. Also keep each Shen function it looks up.

It links against nothing: `shen_vm` is a pointer to a table of functions, which the wrappers in `shen.h` call through. `shen.h` opens with the rules and lists every function.
`SHEN_ADAPTER`, written once outside any function, exports the `SHEN_API_VERSION` the library was built against: a
runtime whose table has another raises `foreign: mine was built for Shen C API 1, and this runtime's is 2: build it
again` at the first call into it, where calling through that table would jump anywhere. `SHEN_EXPORT` marks each
function Shen calls, which Windows' toolchains then need, as they export only what is marked.

- **A value is valid until the next call that may allocate,** unless it is in a root. Reads do not allocate, so a loop over a list needs no root.
- **Never nest two allocating calls in one expression:** `shen_cons(vm, shen_cons(vm, a, b), c)` may read `c` before or after the inner call.
- **Errors are values.** `shen_raise` and `shen_raise_value` give `SHEN_ERROR`, for C to return; so does `shen_call` when nothing in the callee caught the error,
  and C returns it, or reads `shen_exception` and goes on. No `longjmp` crosses C, so a library calling back is safe.
- **Roots** — `shen_root(vm, &local)` keeps a local up to date. `shen_unroot(vm, n)` drops the last n locals rooted by this procedure.
  Trying to pop automatic arguments or a caller's roots ends the process. Returning, even with an error, drops any remaining locals.
  `shen_root_new` gives a `shen_root_box` that outlives the call, for a callback's closure, say. Deleting one needs no `shen_vm` and no lock, so it can be done from anywhere.
- **Waiting:** `shen_release` and `shen_acquire` mark where C waits, as `blocking` does for a whole call, and change nothing now. Between them, touch no value.
- **Threads:** a callback must come on the thread that called the library: a thread the runtime did not start cannot call in.
- **Memory:** nothing malloc'd by one side is freed by the other, and no `FILE *` crosses.

**Reads never allocate or raise.** One of the wrong type gives `SHEN_NONE`, or NULL, or as `shen.h` says.
`shen_memory` gives what the byte primitives read, for C to read and never write: a buffer's bytes, a
string's, or the memory of a pointer given a length, as a mapped file is.

`shen_vector_length(vm, v)` and `(shen-jit.absvector-length V)` both give the
physical slot count. For a Shen `(vector N)` this is `N + 1`. For an invalid
type the C read returns −1 and the KLambda primitive raises an error.

| Area | Functions in `include/shen.h` |
| --- | --- |
| Constants | `SHEN_NIL`, `SHEN_FALSE`, `SHEN_TRUE`, `SHEN_ERROR`, `SHEN_NONE`, `SHEN_API_VERSION`, `SHEN_ADAPTER`, `SHEN_EXPORT` |
| Predicates | `shen_is_fixnum`, `shen_is_string`, `shen_is_pair`, `shen_is_vector`, `shen_is_symbol`, `shen_is_float`, `shen_is_bytes`, `shen_is_procedure`, `shen_fits_fixnum` |
| Reading | `shen_fixnum`, `shen_number`, `shen_head`, `shen_tail`, `shen_vector_length`, `shen_vector_ref`, `shen_symbol_name`, `shen_string_bytes`, `shen_string_copy`, `shen_bytes_data`, `shen_memory`, `shen_pointer`, `shen_global`, `shen_function` |
| Making & writing | `shen_make_fixnum`, `shen_make_bool`, `shen_make_float`, `shen_make_string`, `shen_make_bytes`, `shen_cons`, `shen_make_vector`, `shen_intern`, `shen_make_pointer`, `shen_vector_set` |
| Roots | `shen_root`, `shen_unroot`, `shen_root_new`, `shen_root_get`, `shen_root_set`, `shen_root_delete` |
| Calling & errors | `shen_call`, `shen_raise`, `shen_raise_value`, `shen_exception`, `shen_exception_message` |
| Waiting | `shen_release`, `shen_acquire` |

**Mistakes end the process, with a message naming the procedure:** passing `SHEN_NONE` or `SHEN_ERROR` on, returning `SHEN_NONE`, or a value left over
from before a collection, where that can be seen. So test with `SHEN_JIT_GC_STRESS=1`: every allocation then collects, and every read checks its value too, which finds
most of what breaks the first rule. A value that a collection had already kept, and that then lives through an even number more, points back into the heap, as the two spaces take turns, and goes unseen.

A callback from a library that takes userdata needs nothing more. It runs inside the foreign call that started it, so `vm` is still valid:

```c
struct walk { shen_vm *vm; shen_root_box *fn; int failed; };

static int walk_callback(void *data, int i)
{
    struct walk *w = data;
    shen_value x = shen_make_fixnum(i);
    shen_value r = shen_call(w->vm, shen_root_get(w->fn), 1, &x);
    if (r == SHEN_ERROR)
        w->failed = 1;
    return r == SHEN_ERROR;
}
```

## How it works

A foreign function is a `T_FOREIGN` object with a procedure's tag. Its header holds the arity, so the JIT can check the type and argument count in one comparison. The three words after the header are `[entry][desc][address]`. Every foreign function enters through the same SLJIT stub, beside
the arity and compile stubs. So no instruction is new and there is no code per signature. `desc` is an absvector that `lib/ffi.shen` builds, of the name, the library, its file names, the C name, the result, the flags, the kind of a
pointer returned, and the argument types.

The stub publishes the window, calls `h_foreign`, jumps to the unwinder on `V_CLEARED`, and returns through slot 0.

`h_foreign` (`src/runtime/ffi.c`) reads the procedure and the arguments from the window. It shares the cached address check and first-call lookup with the slow path for calls in float registers. It converts the arguments into words and doubles and calls through a cast:

- **POSIX:** integers and doubles take their registers independently, so two casts, for an integer and a double result, fill all of them, and a function reads those it has.
- **Win64:** the first four arguments each take a register by position, so there are 16 casts, by which of them are doubles, for each kind of result, with later arguments as raw stack words.
- **Variadic:** a cast for each number of fixed arguments, as functions of their own and not inlined. As cases of one `switch`, Apple clang made one call of the three, with the last's type.

C for Shen is given the address of `vm->api`, whose first word is the table, and the runtime finds its `VM *` by offset. So the extension links against nothing, on any target. Exporting symbols from the executable would have worked on one of the release configurations: a static glibc executable gives
`undefined symbol` to a library calling into it, and a stripped macOS executable exports nothing.

`shen_call` wraps `jit_call_nested`, which pushes a handler with no catch address. `h_unwind` pops it and returns NULL, so the adapter returns `V_CLEARED`, and an error never jumps across C frames. The handler is not quiet, so the message is built for C to read.

A root that outlives a call is four words that never move: its table, its value, a link and the VM that made it. `shen_root_delete` takes no `shen_vm`, so the wrapper finds the table in the root itself. It pushes the root on its VM's lock-free list, which that VM drains at the next
`shen_root_new`, collection or its end. The link is apart from the value because a collection may be writing the value while another thread deletes it.
The VM allocates boxes in chunks of 256. A collection visits only boxes handed out at least once. The VM clears deleted boxes before reusing them.

Isolates call foreign functions from several threads at once, so those must be safe to call so. Loading a library
takes a lock around the cache of those loaded.

**A later collector.** C reads through calls, allocates through calls, and writes only through `shen_vector_set` and `shen_root_set`, which is where a write barrier would go, and holds nothing across an allocation except in roots. The header names no tag, header bit or layout but
the fixnum encoding and a few constants. The one assumption left is that the heap does not move while C makes no API call, which `shen_bytes_data`, `shen_string_bytes` and `shen_memory` need and any stop-the-world collector gives.
