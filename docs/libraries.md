# Using libraries

Use the [module reference](#module-reference) to find a library by task or check its
[native dependencies](#native-dependencies). Load a [module](modules.md) with `-m` before
the file that uses it. Shen/JIT loads its dependencies first. A [saved program](programs.md#saving-a-program)
keeps the modules already loaded.

For example, load file I/O before running `program.shen`.

```sh
shen-jit eval -m io/file -l program.shen
```

A library of several parts lives in a directory (`io/`, `http/`, `process/`, `git/`, `hyperloglog/`, `net/`); the
others sit directly in `lib/`, each with a `.shenmod` descriptor and, for typed APIs, its companion source files.

The libraries use namespaces, and code outside a namespace writes their qualified names as they are, such as
`buffer.length`. Inside a namespace, a dotted prefix that the namespace does not declare stays local, in types as
in calls: without its `(use buffer)`, `example.bytes` below would read `buffer.length` as
`example.bytes.buffer.length`, and the type `buffer.view` as `example.bytes.buffer.view`. So a namespace client
declares each library it names with `use`, which keeps its prefix or gives it another, or imports its exported
names. System functions, such as `module.use`, keep their names in any namespace.

```shen
(shen.x.namespace example.bytes
  (use buffer)
  (use cursor => c)
  (export first-byte)

  (define first-byte Text -> (c.read (c.new (buffer.from-string Text)))))

(example.bytes.first-byte "A")    \\ 65
```

Exports include the public operations and types, and the support operations shared by libraries, such as
`buffer.check` and `io.record`. HTTP, I/O and subprocess libraries contribute to their respective namespaces
across several modules. `native` and `ffi` extend the runtime's `shen-jit` namespace, which stays open.
Use `preclude` and `include` with the name of the datatype whose rules you want to control.
Handwritten rules include `io.t`, `option.t`, `json.t` and `http.request.t`, plus `isolate.t` and
`channel.t` in the image. For example, `(preclude [io.t])` removes I/O setting rules while
leaving the shared `result.t` and `option.t` rules active.
What counts bytes is a `fixnum` for typed clients, from [`numbers`](numbers.md), which the byte libraries require:
indices, offsets, positions, lengths, sizes, counts and limits of bytes, and bytes themselves. Durations,
ports, status codes, descriptors and counts of other things stay `number`. A `fixnum` is not a `number`, so
typed code compares and computes these with `fx<`, `fx+` and the rest, or converts with `fx->number` and
`fixnum`. An integer literal can supply an expected `fixnum`. Use `(fixnum N)` when a binding needs that type
before its consumer sees it.

Namespace qualification applies to symbols in data too. Preserve a DSL's keywords with `with-externals`
around its form, while its definition names and references still resolve normally:

```shen
(shen.x.namespace example.numeric
  (export sum-to)

  (with-externals [define-native word for return-word]
    (define-native sum-to (N)
      (word Acc 0)
      (for I 0 N (word Acc (+ Acc I)))
      (return-word Acc))))
```

Load the module `native` before reading that example. Result constructors can be imported from `result`. Symbols such as
`read-write` and `chunk-size` keep their original spelling. A namespace client must preserve such vocabulary with
`externals` or import it when the library exports it. `shadow` makes a system name local to a namespace;
the libraries use it where a local operation would otherwise resolve to a kernel or stlib function.

## Native dependencies

Libraries that do not require `ffi` work on static Linux builds too; those that call C through [the FFI](ffi.md)
need a dynamic build. Several libraries also have a small C adapter of their own, built once with a C compiler:
filesystem operations (`make fs`), subprocesses (`make process`), Tree-sitter (`make tree-sitter`, needing Tree-sitter
0.25 or later and a compiled grammar), curl (`make curl`, needing libcurl), local Git (`make git`, on POSIX with zlib,
which also builds `fs`), and Linux TUN/TAP (`make tun`, Linux only). In a binary archive,
`sh lib/build-NAME.sh lib/shen-NAME.so` builds `fs`, `process`, `tree-sitter` and `curl` (with `.dll` in place of `.so`
on Windows), and `sh lib/git/build-native.sh lib/shen-git-native.so` builds `git`'s adapter. Loading a library never
compiles its adapter: it looks for it in `build/`, `lib/` and the current directory, then in those from the
executable's directory, or where its `*adapter-files*` says, if that is set before loading. A built program finds an
adapter shipped beside it, or in its `lib/`.

## Module reference

| Modules | What they provide | Static Linux | C adapter | Reference |
| --- | --- | --- | --- | --- |
| `numbers`, `floats`, `word`, `words` | Typed fixnums, floats, 64-bit words and unboxed arrays | Yes | No | [Numbers](numbers.md), [Floats](floats.md), [Word](word.md), [Words](words.md) |
| `bignum` | Bignums, over GMP | No | No | [Bignums](bignum.md) |
| `smt`, `refine`, `buffer/contracts` | Formulas over the integers, and conditions proved as typed code is checked, with those of buffers (experimental) | Yes | No | [Formulas](smt.md), [Conditions](refine.md) |
| `prop`, `prop/smt` | Property-based testing with choice-stream shrinking, edge-value biasing and optional SMT seeding | Yes | No | [Property-based testing](prop.md) |
| `egraph`, `egraph/smt` | E-graphs, bounded equality saturation, extraction and optional SMT rule verification | Yes | No | [E-graphs](egraph.md) |
| `type-errors` | Where a type error is in its file, loaded by the REPL and the launcher after one | Yes | No | [Type error locations](type-errors.md) |
| `option`, `result` | Optional values and typed error results (`let-ok`) | Yes | No | [Option](option.md), [Result](result.md) |
| `buffer`, `cursor`, `bytes` | Checked byte views, cursors and SIMD byte scans/conversions | Yes | No | [Buffers](buffers.md), [Bytes](bytes.md) |
| `layout`, `codec`, `grammar`, `regex`, `json` | Binary wire layouts, binary record codecs, compiled byte grammars, linear-time regular expressions and JSON | Yes | No | [Layout](layout.md), [Codecs](codec.md), [Grammar](grammar.md), [Regex](regex.md), [JSON](json.md) |
| `markdown` | Experimental Markdown subset. `(markdown.parse Text)` returns blocks with inline nodes, and `markdown.plain` reads their inline text | Yes | No | [Parser and block forms](../lib/markdown.shen) |
| `io`, `frame`, `deadline` | Bounded chunk I/O over memory, binary framing and deadlines | Yes | No | [Chunk I/O](io.md), [Framing](framing.md), [Deadlines](deadlines.md) |
| `io/file`, `io/socket`, `clock`, `socket` | File/socket I/O endpoints, monotonic clock and TCP sockets | No | No | [Chunk I/O](io.md), [Socket I/O](io-sockets.md), [Sockets](sockets.md) |
| `fs`, `process`, `process/io` | Filesystem operations, child processes and pipelines | No | `make fs`, `make process` | [Filesystem](fs.md), [Processes](processes.md) |
| `net/*` (in-memory) | Zero-allocation IPv4/IPv6, UDP, TCP, ICMP, DHCP, DNS, multicast | Yes | No | [Networking](networking.md), [UDP](net-udp.md), [TCP](net-tcp.md) |
| `net/tun` | Linux TUN and TAP packet device bridge | No | `make tun` (Linux) | [Linux TUN/TAP](net-tun.md) |
| `http`, `http/request`, `http/response` | HTTP/1.1 head, request and response framing | Yes | No | [HTTP head](http-head.md), [HTTP](http.md), [Streaming](http-streaming.md) |
| `http/server`, `http/listener` | Concurrent HTTP/1.1 servers over isolates and sockets | No | No | [HTTP servers](http-listener.md) |
| `curl` | HTTP/HTTPS client over libcurl | No | `make curl` | [libcurl](curl.md) |
| `datalog`, `hyperloglog`, `parallel` | Compiled Datalog, HyperLogLog++ sketches and parallel map | Yes | No | [Datalog](datalog.md), [HyperLogLog++](hyperloglog.md), [Parallel](parallel.md) |
| `sqlite`, `tree-sitter`, `git` | SQLite, Tree-sitter syntax/queries and local Git repositories | No | `tree-sitter`, `git` | [SQLite](sqlite.md), [Tree-sitter](tree-sitter.md), [Git](git.md) |
| `native`, `ffi`, `memory`, `mmap`, `handle` | Handwritten native code, C FFI, off-heap memory, mmap and handles | `native`, `handle` | No | [Native](native.md), [Calling C](ffi.md), [Off-heap](memory.md) |
