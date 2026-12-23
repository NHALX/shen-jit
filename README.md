<picture>
  <source media="(prefers-color-scheme: dark)" srcset="assets/shen-jit-logo-dark.png">
  <img alt="Shen/JIT" src="assets/shen-jit-logo-light.png">
</picture>

# Shen/JIT

A native implementation of [Shen](https://shenlanguage.org): every function compiles to machine code, through a
register bytecode and a whole-function JIT. The lowerer is written in Shen. The runtime, including
its ARM64 and x86-64 code generators, is written in [Shen/0](src/runtime/README.md).

It passes the kernel's test suite, the extension tests and the contract examples, on macOS on arm64, on Linux on
x86-64 and arm64, and on Windows on x86-64.

**[The guide](https://tizoc.github.io/shen-jit/)** covers installing, using and building it. Its source is
[docs/guide.md](docs/guide.md), and release archives carry it rendered.

Executables are on the [releases](https://github.com/tizoc/shen-jit/releases) page. From a checkout:

```sh
make deps
make
build/shen-jit
```

[Example applications](docs/examples.md) include an HTTP service backed by SQLite,
a local Git client and tools for tracing calls in Shen and C. To explore this repository, see
[Reviewing changes](docs/changes.md).

[docs/](docs/) has how it works, [AGENTS.md](AGENTS.md) how to work on it, and [CHANGELOG.md](CHANGELOG.md) what each
release changed.

## License

Shen/JIT is under the BSD 3-clause license: see [LICENSE](LICENSE). The port and some tests hold definitions from the
Shen kernel, whose licence is in [LICENSE-shen-kernel.txt](LICENSE-shen-kernel.txt), and so does the executable.
The optional C reference and its vendored SLJIT and xxHash live in `legacy/` in the Git checkout.
The optional [Shen grammar for Tree-sitter](vendor/tree-sitter-shen/UPSTREAM.md) is MIT-licensed.
