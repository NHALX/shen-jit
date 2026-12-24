# Getting started

## Install

Each [release](https://github.com/tizoc/shen-jit/releases) has an archive for each platform, holding two
executables, the optional libraries, this guide, the example applications and the tests: `shen-jit`,
`shen-jit-stlib`, which has the [standard library](programs.md#the-standard-library) loaded, `lib/`, `include/`,
`guide/index.html`, `example-apps/` and `tests/`.

| Platform | Archive | Can load C libraries |
| --- | --- | --- |
| macOS, arm64 | `shen-jit-VERSION-macos-arm64.tar.gz` | Yes |
| Linux, x86-64 | `shen-jit-VERSION-linux-x86_64.tar.gz` | Yes |
| Linux, arm64 | `shen-jit-VERSION-linux-arm64.tar.gz` | Yes |
| Linux, x86-64, static | `shen-jit-VERSION-linux-x86_64-static.tar.gz` | No |
| Linux, arm64, static | `shen-jit-VERSION-linux-arm64-static.tar.gz` | No |
| Windows 10 or later, x86-64 | `shen-jit-VERSION-windows-x86_64.zip` | Yes |

On Linux, take a dynamic build unless your system is too old for it or has a different C library: dynamic builds
use unversioned glibc imports and are tested against an older glibc so that they run on newer ones. A static build runs anywhere, but cannot
[call C](ffi.md). The executable is the whole installation, so copy it anywhere, such as a directory on your
`PATH`, unless you use the libraries in `lib/`: keep that directory beside the executable, or name it in
`SHEN_JIT_PATH` ([Modules](modules.md)).

```sh
tar xzf shen-jit-VERSION-linux-x86_64.tar.gz
cd shen-jit-VERSION-linux-x86_64
./shen-jit --version
```

If macOS refuses to run a downloaded executable, clear its quarantine: `xattr -dr com.apple.quarantine .` in the
directory you unpacked.

### From source

A source archive includes the generated stage 0 files. The Shen/0 compiler
runs on a compatible Shen/JIT launcher. Use `make deps-seed` to fetch and
verify the pinned host, or set `SHEN0_HOST` to a local executable. You need
Make, shell utilities and, for the download, curl. macOS also uses codesign.
See [independent recovery](building.md#bootstrap-the-shen0-runtime) to
start from Shen/Scheme, or use the separate [offline bootstrap kit](building.md#offline-recovery-from-source) with Chez Scheme.

```sh
tar xzf shen-jit-VERSION.tar.gz
cd shen-jit-VERSION
make deps-seed
make                              # build/shen-jit
make stlib                        # build/shen-jit-stlib
make install PREFIX=/usr/local    # copies build/shen-jit to PREFIX/bin
```

`make install` copies only `shen-jit`, under `DESTDIR` if that is set. It leaves out `shen-jit-stlib` and the libraries in `lib/`,
which an installed executable finds through `SHEN_JIT_PATH`.

`make` and `make release` produce the same Shen/0 executable. It carries
the differences needed to produce a smaller native runtime for [closed builds](modules.md#closed-builds).
`make STATIC=1`
on Linux builds a standalone executable that uses the kernel directly. It needs
`/proc/self/exe` and cannot load shared libraries.

The JIT generates and executes native code at runtime: macOS uses `MAP_JIT` with per-thread write protection,
Linux maps separate writable and executable views of a `memfd` (briefly adding write permission when rewriting
code on x86-64 under Rosetta), and Windows maps separate writable and executable views of a `PAGE_EXECUTE_READWRITE` section.
A system that forbids runtime code generation or those memory permissions will not run it.

For a checkout, [`make deps`](building.md) fetches the Shen kernel, an earlier release of
Shen/JIT and shen-compose.

### On Windows

Shen/JIT builds natively on 64-bit Windows 10 or later, in [MSYS2](https://www.msys2.org)'s UCRT64
environment:

```sh
pacman -S --needed make diffutils curl unzip
make deps-seed
make release stlib    # from a source tarball: build/shen-jit.exe, build/shen-jit-stlib.exe
```

The executable imports only standard Windows system libraries and runs from PowerShell or cmd with nothing else installed.

- **Ctrl-C** works as elsewhere. To end the REPL from a console, use Ctrl-Z then Enter, or `(shen-jit.exit 0)`:
  Ctrl-D is not the end of input there.
- **Not available:** `SHEN_JIT_PROFILE`, `SHEN_JIT_PERF_MAP`, and scripts that run directly through `#!`.
- **`(get-time run)`** is elapsed time, not processor time.
- **File names** are UTF-8, as elsewhere: one outside ASCII, given to `open`, `load`, `-l`, `build`, `SHEN_JIT_PATH` or
  `SHEN_JIT_IMAGE`, or in the directory the executable runs from, reaches Windows as UTF-16.
- **Non-ASCII text** at the console has not been tested.

## First steps

With no arguments, `shen-jit` starts the REPL.

```repl
(0-) (+ 1 2)
3

(1-) (define greet Name -> (cn "hello, " Name))
(fn greet)

(2-) (greet "world")
"hello, world"

(3-) (map (+ 1) [1 2 3])
[2 3 4]
```

Errors name the value they are about, and show where they happened:

```repl
(4-) (define test X Y -> (+ X Y))
(fn test)

(5-) (test 1 "A")
"A" is not a number
  in test
```

- **Ctrl-C** drops a partial expression at the prompt. During evaluation it raises a keyboard interrupt
  (ID 1), including while waiting for input or on a channel. `trap-error` lets it pass. A program can
  [catch it with `shen-jit.trap-interrupt`](ffi.md#catching-an-interrupt-in-klambda) or run cleanup
  with `shen-jit.finally`. If the interrupt reaches the prompt, the REPL asks the isolates spawned by
  that evaluation to stop at their next channel operation or `isolate.check-kill`. Earlier isolates go on.
- **Ctrl-D** ends the REPL. On Windows, use Ctrl-Z then Enter, or `(shen-jit.exit 0)`.
- **Line editing:** the REPL has none of its own. For history and arrow keys, run it under
  [rlwrap](https://github.com/hanslub42/rlwrap): `rlwrap shen-jit`.

Next, [write a Shen program](language.md) or [run a file from the command line](cli.md).
