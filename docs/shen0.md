# Shen/0

Shen/0 is a statically checked subset of Shen for systems programming. The compiler lives in
[`tools/shen0/`](../tools/shen0/README.md), runs on hosted Shen, checks types, borrowing and service
permissions, and writes native ARM64 or x86-64 executables and shared libraries directly, with no C
compiler, linker or external code generator in the build path.

The `/0` reflects both what it is and where it sits:

- **Zero runtime of its own.** A Shen/0 program runs without an interpreter, garbage collector or
  managed heap unless it implements them itself.
- **Layer 0.** It is the ground-floor layer that full Shen/JIT is built on. The production runtime
  in [`src/runtime/`](../src/runtime/README.md) (its collector, whole-function JIT, isolates, FFI and
  launcher) is written in Shen/0.

Shen/0 is still experimental and is currently focused on building Shen/JIT itself.

## Compiling a small program

Shen/0 source files use `.shen0`. This program
([`lines.shen0`](../tools/shen0/examples/lines/lines.shen0)) counts lines, like `wc -l`:

```shen
\\ Print how many lines standard input has, as wc -l does.
(defstruct total (lines : usize))
(mutable total)

(define newlines {(slice u8) --> usize --> usize --> usize}
  Bytes I N -> N where (>= I (length Bytes))
  Bytes I N -> (newlines Bytes (usize.inc I) (wrap+ N 1)) where (= (at Bytes I) 10)
  Bytes I N -> (newlines Bytes (usize.inc I) N))

\\ io.chunks lends each chunk to add. Returning 1 asks for the next.
(define add {(ref total) --> (slice u8) --> i32}
  Total Chunk ->
    (do (total.lines-> Total (newlines Chunk 0 (total.lines Total)))
        1))

(define print {usize --> i32}
  N -> (let _ (if (> N 9) (print (quot N 10)) 0)
            Digit (stack-bytes 1 [(u8.truncate-usize (wrap+ 48 (rem N 10)))])
         (io.write 1 (read-only Digit))))

(define lines.run {i32 --> i32}
  Input ->
    (let Total (stack-record total)
         Status (io.chunks Input (add Total))
      (if (= Status 0)
          (do (print (total.lines Total)) (io.write 1 (bytes "c#10;")))
          Status)))
```

- `newlines` is ordinary Shen: clauses, guards and a tail call, which compiles to a loop. Numbers are
  machine integers, so arithmetic says what it does on overflow: `wrap+` wraps.
- Nothing is allocated on a heap. `Total` is a record on the stack, passed by reference, and
  `io.chunks` reuses one 64 KiB buffer.
- `io.chunks` lends each `Chunk` to `add` as a read-only view, which cannot outlive the call. The
  compiler specializes the read loop for `add`, so there is no closure.
- Every access to a view needs a proof that it is in bounds. Here the first guard gives it. With `>`
  in place of `>=` the program does not compile:

  ```text
  in newlines: unproved byte access [at Bytes I], need (usize.< index (length view))
  for this same index and view
  ```

Startup and the services a program may use depend on the platform, so each has a small file with
`main`. For Linux it is [`lines-linux.shen0`](../tools/shen0/examples/lines/lines-linux.shen0):

```shen
(define main {i32 --> usize --> i32}
  _ _ -> (lines.run 0))
```

A manifest, [`lines-linux.program`](../tools/shen0/examples/lines/lines-linux.program), joins the two
files and requests the services, here reading in chunks and writing to files:

```shen
(pre.program app)
(linux chunks file-out)
(source app "lines-linux.shen0" lines)
(source lines "lines.shen0")
```

From a checkout with `build/shen-jit` built, compile it on Linux ARM64 and run it:

```sh
build/shen-jit script tools/shen0/compile.shen --program linux-arm64 \
  tools/shen0/examples/lines/lines-linux.program /tmp/lines
chmod +x /tmp/lines
/tmp/lines < README.md
```

On macOS ARM64, sign the output before running it:

```sh
build/shen-jit script tools/shen0/compile.shen --program macos-arm64 \
  tools/shen0/examples/lines/lines-macos.program /tmp/lines
chmod +x /tmp/lines
codesign --sign - /tmp/lines
/tmp/lines < README.md
```

Any host can compile for any target. The other two are `linux-x86-64`, with the same Linux manifest,
and `windows-x86-64`, with `lines-windows.program`. The Linux executables take under 1.5 KB and use no
C library.

Add `--report` before the target to print inlining and function sizes, or run
`tools/shen0/analyze.shen` to inspect reachability and effects. A program that needs no services can
be a single file, compiled without `--program`, such as
[`choose.shen0`](../tools/shen0/examples/choose.shen0).

## How it differs from ordinary Shen

Shen/0 keeps Shen's syntax, pattern matching and type annotations, while restricting every form to
something with a direct native representation. Arbitrary Shen runs only in the compiler, never in
the generated binary.

| Area | Ordinary Shen | Shen/0 |
| --- | --- | --- |
| Values | Tagged heap values, lists, bignums/floats | Fixed-width integers (`i8`..`u64`, `usize`), `word.t`, `boolean`, `float`, `(result.t (E * A))` |
| Memory | Managed heap with garbage collection | Stack buffers, mutable structs (`defstruct` + `mutable`), word/byte `layout`s, arenas and scoped views (`slice`, `span`) |
| Safety | Runtime tag and bounds checks | Compile-time type, scope and borrow checks, plus bounds checks (with optional SMT elimination via `--smt`) |
| OS access | Primitives and loadable FFI libraries | Explicit platform service headers; code can only call services it requests |
| Compilation | Whole-function baseline JIT at runtime | Ahead-of-time whole-program checking, inlining, pruning and ELF/Mach-O/PE emission |
| Dynamic features | `eval`, runtime closures, REPL macros | None at runtime; explicit deterministic `(host-macros ...)` at compile time |

A few mechanisms worth knowing when reading Shen/0 code:

- **Named constants and enums.** `(constant name N)` and `(enum group a b ...)` declare
  compile-time integers written `#name` and `#group.a`, typed from context.
- **Scoped views and borrowing.** `(slice T)` (read-only) and `(span T)` (writable) carry a base
  and element count without copying. `(stack-bytes N)`, `(stack-record T)` and arena allocations
  stay confined to their lexical scope; no view or `(ref T)` may escape through a return value.
- **Namespaces.** `(namespace name (export ...) (import ...))` scopes functions, constants, enums
  and layouts across files, with selective unqualified imports such as `(import (storage state))`.
  Exporting controls source visibility only; the compiler
  checks every function, then drops those the program cannot reach.
- **Explicit host macros.** A file may declare `(host-macros "file.shen" (guest-name expander))` to
  run pure hosted Shen expanders before namespace resolution and typechecking, ignoring ambient
  REPL macros.

## What `--unsafe` allows

The compiler proves what it can see: types, the lifetime of views and arenas, and the bounds of every
access through a view. Some services do what it cannot check, such as reading and writing any address
(`vm-memory`), calling C (`ffi`), or making direct system calls and running generated code on Linux
(`raw-linux`, `jit`). A program must name each of these in its header, and the compiler refuses them
without `--unsafe`:

```shen
(linux layout vm-memory)
```

The flag turns no check off. Under it, an unproved index into a view or a handle to the wrong kind of
record is still an error. What it leaves to the programmer is that an address given to such a service
is valid, in range and still live.

Shen/JIT's own runtime is built with `--unsafe`, since a collector and a JIT need raw memory. Its types
and views are checked, but the compiler does not prove it memory-safe: that rests on its tests, which
include collecting at every allocation.

## Shared libraries

Shen/0 emits native shared libraries (`.so`, `.dylib`, `.dll`) directly using `c-export` in place
of `main`:

```shen
(c-export "answer" add)
(define add {usize --> usize --> usize}
  A B -> (wrap+ A B))
```

```sh
build/shen-jit script tools/shen0/shared.shen linux-x86-64 answer.shen0 libanswer.so
```

The same driver targets `linux-arm64`, `linux-x86-64`, `macos-arm64` (sign with `codesign -s -`
locally) and `windows-x86-64`. Exported functions take one to six `usize` (`uintptr_t`) arguments
and return `usize`.

This is what powers both [embedding Shen/JIT in a C or C++ host](ffi.md#embedding-shenjit-in-a-native-application)
and [delivering a closed Shen program as a native library](ffi.md#delivering-a-closed-shen-library).

## How Shen/JIT uses it

Shen/JIT's runtime in [`src/runtime/`](../src/runtime/README.md) is a Shen/0 program compiled with
`tools/shen0/runtime.shen` (and composed from a manifest selecting platform services for macOS,
dynamic or static Linux, or Windows). Because the compiler and runtime are both written in Shen,
Shen/JIT builds itself from source without a C compiler or linker, either from a previous Shen/JIT
release or independently from source via Shen/Scheme or the offline Chez Scheme kit
([Building and testing](building.md#bootstrap-the-shen0-runtime)).

Shen/JIT now owns more of its own implementation, but counting what it depends on, the stack from
source to a running binary is much smaller: the build needs neither the SLJIT library it used to
vendor nor a C toolchain. A single host can also
[cross-compile the runtime](building.md#cross-compiling-the-runtime) for all supported targets. See [How Shen/JIT works](design.md) for how the runtime starts from its
appended image and compiles ordinary Shen.

## Further reading

The full reference documents live in the repository alongside the compiler and runtime:

- [Shen/0 overview and drivers](../tools/shen0/README.md) — compiler scripts, namespaces and host macros
- [Language specification](../tools/shen0/spec.md) — complete grammar, types, borrowing rules, services and shared-library ABI
- [Compiler internals](../tools/shen0/internals.md) — walkthrough from source through lowering, register allocation and machine code
- [Shen/0 runtime layout](../src/runtime/README.md) — directory map, build targets and verification suites
