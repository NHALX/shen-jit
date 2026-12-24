# Shen/JIT guide

Shen/JIT compiles [Shen](https://shenlanguage.org) functions to native code as they first run.
The executable includes the language, compiler and REPL. Start with [a release](getting-started.md#install) for your platform
or explore an existing checkout with the [example applications](examples.md).

With `shen-jit` on your path, try adding one to each number in a list.

```sh
shen-jit eval -e '(map (+ 1) [1 2 3])'
```

The result is `[2 3 4]`.

In the [illustrated architecture guide](architecture.html), follow a list function from
Shen through KLambda and bytecode to machine instructions.

## Getting started

- [Installation and first steps](getting-started.md) — Install a release, build from source and try the REPL.
  <a id="start"></a>
  <a id="install" class="section-link"></a>
  <a id="from-source" class="section-link"></a>
  <a id="on-windows" class="section-link"></a>
  <a id="first-steps" class="section-link"></a>
- [Shen in brief](language.md) — Define functions, match patterns and handle errors.
  <a id="the-language"></a>
  <a id="shen-in-brief" class="section-link"></a>
  <a id="cleaning-up" class="section-link"></a>
  <a id="sealing" class="section-link"></a>
  <a id="differences-from-shenscheme" class="section-link"></a>
- [Shipping programs](programs.md) — Build an executable or save an image.
  <a id="shipping-programs"></a>
  <a id="the-standard-library" class="section-link"></a>
  <a id="saving-a-program" class="section-link"></a>
- [Library catalog](libraries.md) — Load modules, check static build support and find the required C adapters.
  <a id="libraries"></a>

## Language and types

- [Modules and typed programs](modules.md)
  <a id="modules"></a>
- [Type error locations](type-errors.md) — See where in a file a definition fails to typecheck.
- [Managed structs](structs.md)
  <a id="managed-structs"></a>
- [Isolates and channels](isolates.md)
  <a id="isolates"></a>
  <a id="scopes" class="section-link"></a>
  <a id="channels" class="section-link"></a>
  <a id="ending-and-killing" class="section-link"></a>
  <a id="starting-several-outside-a-scope" class="section-link"></a>
  <a id="sharing-data" class="section-link"></a>
  <a id="types-namespaces-and-saving" class="section-link"></a>
- [Optional values](option.md)
- [Results](result.md)
- [Property-based testing](prop.md)
- [Checked conditions](refine.md)
- [Integer formulas](smt.md)
- [E-graphs](egraph.md)

## Numbers

- [Numeric types](numbers.md)
- [Arrays of doubles](floats.md)
- [64-bit words](word.md)
- [Arrays of words](words.md)
- [Bignums](bignum.md)

## Bytes and parsing

- [Buffers and cursors](buffers.md)
- [Byte scans and conversions](bytes.md)
- [Binary layouts](layout.md)
- [Binary codecs](codec.md)
- [Grammars over bytes](grammar.md)
- [Regular expressions](regex.md)
- [JSON](json.md)
- [Tree-sitter](tree-sitter.md)

## Input and output

- [Chunk I/O](io.md)
- [Binary framing](framing.md)
- [Operation deadlines](deadlines.md)
- [Filesystem operations](fs.md)
- [Subprocesses and pipelines](processes.md)
- [Parallel map](parallel.md)

## Networking

- [TCP and UDP sockets](sockets.md)
  <a id="sockets"></a>
- [Socket I/O endpoints](io-sockets.md)
- [Network stack overview](networking.md)
- [In-memory IPv4 and UDP](net-udp.md)
- [In-memory TCP](net-tcp.md)
- [Linux TUN and TAP](net-tun.md)

## HTTP

- [HTTP servers](http-listener.md)
- [HTTP clients with libcurl](curl.md)
- [Requests and responses](http.md)
- [Streaming responses](http-streaming.md)
- [HTTP head framing](http-head.md)

## Data

- [SQLite](sqlite.md) — Open a database, bind parameters and read rows.
  <a id="sqlite"></a>
- [Datalog](datalog.md)
- [HyperLogLog++ sketches](hyperloglog.md)
- [Local Git repositories](git.md)
  <a id="git"></a>

## Examples and tutorials

- [Example applications](examples.md) — Trace a call in Shen or C, run a counter service or replay HTTP responses.
  <a id="example-applications"></a>

## Advanced programming

- [Writing fast programs](performance.md) — Measure allocation and time before tuning loops.
  <a id="writing-fast-programs"></a>
  <a id="close-to-the-machine"></a>
- [Performance history](performance-history.md) — Size, speed and memory of each release, measured together.
- [Bytes and bits](byte-operations.md)
  <a id="bytes-and-bits"></a>
- [Calling Shen from C](ffi.md#calling-shen-from-c) — Load a separate image and call functions by name.
- [Calling C](ffi.md)
  <a id="calling-c"></a>
  <a id="pointers" class="section-link"></a>
  <a id="c-written-for-shen" class="section-link"></a>
- [Memory outside the heap](memory.md)
  <a id="memory-outside-the-heap"></a>
  <a id="files-as-memory" class="section-link"></a>
  <a id="memory-that-releases-itself" class="section-link"></a>
- [Native code by hand](native.md)
  <a id="native-code-by-hand"></a>

## Reference

- [Command line and debugging](cli.md) — Run scripts and expressions, read backtraces and set environment variables.
  <a id="running-programs" class="section-link"></a>
  <a id="debugging" class="section-link"></a>
  <a id="environment-variables" class="section-link"></a>
- [Shen/JIT semantics](semantics.md)

## Internals

- [How Shen/JIT works](design.md) — Follow a program through lowering, compilation and garbage collection.
  <a id="more"></a>
- [Shen/0](shen0.md) — The statically checked Shen subset that builds Shen/JIT's runtime.
- [Bytecode and frames](bytecode.md)

## Contributing

- [Building and testing](building.md) — Choose a test suite and check build prerequisites.
  <a id="building-and-testing"></a>
- [Reviewing changes](changes.md) — Trace a change through the source and browse commit history.
  <a id="reviewing-changes"></a>
