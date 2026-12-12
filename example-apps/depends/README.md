# Dependency analyser

A whole program over the [Datalog library](../../docs/datalog.md): it reads Shen and KL source files, works out what
calls what, and answers questions about it, shipped as one executable. Each `define` of a `.shen` file and each `defun`
of a `.kl` file defines a function; a symbol at the head of a form in its body, or named by `(function F)` or `(fn F)`,
is a call. Forms the language gives meaning to, such as `let` and `if`, are not calls, and a function no file defines
is external. The regular build reads files as Shen does, including macro expansion.

Build it from the repository root:

```sh
build/shen-jit build example-apps/depends/depends.shenmod
```

Its descriptor names the entry point, `(main depends.main)`, and `build` writes `depends`, sealed.

From a release archive, run the same from the archive's root with `./shen-jit`.

### Closed executable

```sh
build/shen-jit build example-apps/depends/depends.shenmod --closed -o depends
```

The builder prepares both Datalog programs and the query pattern used by `--reach`. The closed reader
resolves namespace imports, aliases, exports, shadows and literal externals, including `with-externals`.
It expands common expression forms such as `cases`, `output` and `error`, positional constructors with known
anonymous fields, Datalog forms, fixnum literals and `let-ok`.

Use the regular build for computed externals, named-field constructors or macros outside that set.
Computed externals raise an error in a closed build. Other unsupported forms are analysed as written,
so their call graphs can differ from the expanded code.

## Questions

Run these commands from the same root. The subshell uses the [fixture files](fixture/).
The last command needs a dynamic build and an existing output directory.

```sh
mkdir -p results
(
  root=$PWD
  cd example-apps/depends/fixture || exit 1
  "$root/depends" --root main a.shen b.shen c.kl
  "$root/depends" --reach run a.shen b.shen c.kl
  "$root/depends" --why main b.stop a.shen b.shen c.kl
  "$root/depends" --root main --out "$root/results" a.shen b.shen c.kl
)
```

The first command reports calls, file dependencies, cycles and recursive functions. Give
`--root` once per entry point to include live and dead functions and call depth. Here is the report
for the fixture.

```text
3 files, 8 functions, 16 calls, 7 to 6 external functions
3 file dependencies, 2 files in cycles
  cycle: b.shen, c.kl
4 recursive functions
most called: b.step (2), b.stop (2), helper (2), c.alone (1), c.back (1)
from main: 6 live, 2 dead, 1 deepest at 3 calls
  dead: c.alone
  dead: unused
```

Use `--reach F` for the functions reachable from `F`, including external calls. Use `--why F G`
for one chain of calls or a message that `F` does not reach `G`. The third query gives this
explanation.

```text
main reaches b.stop, as
  main calls run
  run reaches b.stop, as
    run calls b.stop
```

`--out DIR` writes each report relation as a tab-separated file. In this example, `results/dead.tsv`
lists `c.alone` and `unused`.

## What it uses

Two `defdatalog` programs in `main.shen` share the same call facts. The report uses a record
`[at File Index]` for a definition's location, recursion for reachability and file dependencies,
an equivalence for files in the same cycle, negation for dead and external functions, and a count
for the most called. A `min` relation gives each function's depth from the roots even in a cycle.
`--reach` queries this program with `datalog.solve`.

For `--why F G` the second program starts with calls to `G` and works backwards through their
callers. It computes only paths ending at `G`. `datalog.explain` gives the calls in order from `F`.
`--out` writes the report relations with `datalog.relation->bytes` and the
[I/O library](../../docs/io.md), which a static build cannot use for files.

## Test

```sh
sh example-apps/depends/test.sh build/shen-jit .deps/kernel/klambda
```

It builds the executable, checks its answers over `fixture/`, written by hand, and checks that it finds every function
the kernel's KL defines. `make test-datalog` runs it.
