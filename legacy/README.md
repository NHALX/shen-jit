# C reference runtime

This directory preserves the C runtime, SLJIT, xxHash, C harnesses and
packer for recovery and comparison. Both runtimes shared the same
interfaces when the C implementation moved here.

Keep fixes for correctness and portability here. New Shen/0 features
need no corresponding changes here. Bytecode, images, primitive IDs
and the public API can diverge after this boundary.

Run these commands from the repository root after `make deps`.

```sh
make legacy
build/legacy/c-shen-jit eval -e '(+ 20 22)'
make test-legacy
make test-differential
make deps-tree-sitter
make check-legacy-roots
make bench-legacy BENCH_DIR=/path/to/shen-scheme-sources
```

Use `STATIC=1` for Linux static builds. The C implementation and
benchmarks use the matching profile. Use a clean build directory per
profile. `make test-legacy-stress`, `make test-san`, `make test-x86`
(Rosetta), `make measure` and `make load-kernel` retain the older
diagnostics. The last compares the first image re-save strictly.
At the baseline, initial kernel images on macOS can change order on
that first re-save. A second re-save was byte-identical.

For C recovery with no working Shen host, supply the matching generated/
directory from a trusted source distribution in a clean checkout,
then run `make legacy check-generated`. Use
`make SHEN0_HOST="$PWD/build/legacy/c-shen-jit"` to rebuild the production
launcher. Append `.exe` on Windows. The port, stage order and public
header are shared. If those interfaces change, use a complete checkout
from the version that built the older program. To find the first checkout
with both runtimes in their current locations, run
`git log --diff-filter=A --format=%H -- legacy/runtime/main.c` in a full clone.

Production builds and archives exclude this implementation. The
independent recovery instructions are in [Building](../docs/building.md).

The differential test compares the production JIT and its forced helpers
strictly. In this checkout it also runs the C launcher. For invalid Prolog
inputs the runtimes can reject different arguments first. The columns in
`tests/diagnostics.tsv` give the primitive, dynamic count, static count, Shen/0 message and C message
for each known difference. Static builds omit the external pointer inputs. Both runs must reject
the same input. Extra or missing differences fail the comparison.
