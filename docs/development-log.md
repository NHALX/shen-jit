# Development log

This index collects experiments, decisions and measurements by subject. Search for “Rejected”
to find ideas that were tried and set aside. The [guide](guide.md) describes current behavior.

Each measurement belongs to its date and machine. Some compare against an earlier prototype or
use unpublished harnesses and data. To measure the current implementation, run `make bench`
and `make bench-independent`.

## Terms used throughout

- **M3 Max:** an Apple M3 Max MacBook Pro, macOS, arm64. **Ryzen VM:** a Hyper-V virtual machine with 4 cores of an AMD Ryzen 5 5600X, Ubuntu 20.04, gcc 9.4 and glibc 2.31, x86-64.
- **Campaign:** an earlier prototype's benchmark set, 156 timed rows recorded on 2026-10-27 on the M3 Max with Shen/Scheme 0.50 and that prototype: 122 canonical rows in one process, and 34 "other drivers" for calls, Prolog and applications, among them a compile pipeline and a bytecode VM ("realistic" rows).
- **A/B:** interleaved runs of a change against the build just before it. A bare ratio is new time over old time, so below 1 is faster.
- **Open** is the default, with only kernel functions sealed. **Sealed** is `--seal`, with user definitions sealed too.
- **Kernel suite:** the Shen kernel's own test suite, which mostly loads and typechecks code.
- **CACHE** is the saved register holding the last result. **Stage 0** and **stage 1** are the build's stages.

## Find an experiment

Choose a topic below or search the whole history from the repository root. For example,
`git grep -in "inlining" -- docs/development-log/` finds both accepted and rejected experiments.

## The JIT and native code generation

- [JIT compilation, calls, registers and code layout](development-log/jit.md)

## The collector, memory, the guest stack and images

- [Garbage collection, heap limits and saved images](development-log/collector.md)

## The lowerer, the bytecode, the kernel port and Prolog

- [Lowering, bytecode and inlining](development-log/lowerer.md)
- [Kernel overrides, Prolog, structs and bootstrapping](development-log/kernel.md)

## Runtime, threads, platforms and usability

- [Threads, isolates, shared storage and parallel execution](development-log/isolates.md)
- [Platforms, releases, documentation and test infrastructure](development-log/platforms.md)
- [Change maps and the history server](development-log/change-map.md)
- [The REPL, errors, profiling and saved programs](development-log/cli.md)
- [Grammars, streaming input and typed parsers](development-log/grammars.md)
- [HTTP, JSON and the SQLite service](development-log/http.md)
- [Sockets, deadlines and the fault proxy](development-log/proxy.md)
- [Framing, subprocesses, source analysis and the filesystem](development-log/systems.md)
- [Binary layouts, TCP, UDP and packet networking](development-log/networking.md)
- [Buffers, I/O and measurements across libraries](development-log/libraries.md)

## Modules and typed programs

- [Modules, executables and typed rules](development-log/modules.md)
- [Numeric types, registers, inlining and checked access](development-log/registers.md)
- [Path tracing, numeric compilation and arrays](development-log/numeric.md)
- [Results, proofs, contracts, regular expressions and codecs](development-log/contracts.md)
- [Shared code and consistency across libraries](development-log/coherence.md)

## C FFI

- [Calling C, GMP and native libraries](development-log/ffi.md)

## Datalog

- [Datalog storage, evaluation and queries](development-log/datalog.md)

## Byte helpers in native code

- [Native byte operations](development-log/bytes.md)

## HyperLogLog++

- [HyperLogLog++ measurements](development-log/hyperloglog.md)

## Local Git repositories

- [Local Git operations](development-log/git.md)

## Benchmark results

- [Benchmark workloads and results](development-log/benchmarks.md)
- [Shared library interrupt costs](development-log/benchmarks.md#shared-library-interrupt-costs)
