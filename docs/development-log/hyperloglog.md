# HyperLogLog++ measurements

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

- **HyperLogLog++ over one hashing primitive** (2026-11-21, Apple M3 Max, against an earlier version of the library
  that hashed in Shen). `lib/hyperloglog/` keeps 25-bit sparse cells in an open-addressed table, becomes one byte a
  register when the table would outgrow the dense size, and corrects the dense estimate by a table that
  `tools/hyperloglog-calibrate.c` generates by simulation. Keys are hashed by `shen-jit.xxh64`, the vendored XXH64
  with seed 0, which stores the hashes of K keys of N bytes as words: some 30 lines of C against 367 of the
  library. A call to C costs about 6.5 ns, as one of `shen-jit.copy-bytes` does, and XXH64 of 32 bytes 2 more, so
  `add-fixed!` hashes eight keys a call. A key's hash goes into 8 bytes the sketch keeps, and the function that
  reads it into a register is the one that updates the sketch: passed to a call the lowerer did not inline, the
  word would be boxed. A loop that calls `insert-sparse` keeps nothing in registers either, so a batch's sparse
  cells are made first, by a loop that calls nothing, and inserted after. Warm sketches take every kind of key
  with no collection under allocation stress. Median of seven alternating runs of the test's `bench`, 2,048 keys
  of 32 bytes, in ns a key, earlier version first: prehashed into a dense sketch 1.59 and 1.59, views 12.8 and
  17.0, strings 28.0 and 13.3, packed keys 4.13 and 7.23; from an empty sparse sketch, views 40.9 and 45.7, and
  packed keys 12.2 and 26.8.
- **Rejected: XXH64 written in Shen, fused with the sketch's updates** (2026-11-21, Apple M3 Max). The earlier
  version wrote XXH64 in native code and fused it with sparse and dense updates in loops made for 8-, 32- and
  128-byte keys and for runs of views sharing a buffer: 30 generated native functions over a traversal module,
  four new instructions (a paired 64-bit load, multiply-add, a 64-bit leading-zero count and a checked byte
  maximum store), 32 word registers in place of 16, and a lowerer pass that inlined hand-written native code
  into typed callers so that a hash stayed in a register: 1,003 lines of libraries and 310 of runtime and
  lowerer. Its packed keys were faster, as above, but a string, the key Shen programs count most, was copied
  to a buffer first, and only a benchmark's shapes took the fused loops. Also dropped from it, for having no
  user: `define-layout-fold`, a typed scan of packed records by a layout.
- **A cheaper call to C: measured, and left** (2026-11-21, Apple M3 Max). Views and strings spend much of their
  time in the call to `shen-jit.xxh64`, which costs what every primitive taking its arguments through C does.
  Filling a sparse table from empty, growth included, took about 20 ns a key in typed Shen by the rows above,
  against about 9 in the earlier version's native loop: the next entry brings it to 11.4. A loop of calls of
  `shen-jit.xxh64` took 4.1 ns with no key, 2.8 in a build where the primitive returned at once, and 6.1 with one
  key of 8 bytes. So the call itself is 2.8 ns, publishing the frame, the arguments through the VM and the
  registers saved and loaded around it, and the checks of its arguments 1.3, their loads of the objects' headers:
  computing the range's bound with an overflow-checked product in place of a division changed nothing. A path in
  registers for C functions of a byte range giving a word, as typed programs have for functions of doubles, would
  need a way to declare them, the lowerer to pass a checked range's address, and a leaf call in the JIT, to save
  at most some 3 ns of a string key's 13.4, in the one library with such a function. Left until a second caller
  needs it.
- **Merges and runs of sparse cells in native code** (2026-11-21, Apple M3 Max, against main before it). The
  third step of vector registers, for this caller: `vmax`, `vmin`, `v+`, `v-` and `vandnot`, each byte's unsigned
  maximum and minimum, wrapping sum and difference, and and-not, encoded by hand on both targets, as UMAX, UMIN,
  ADD, SUB and BIC, and PMAXUB, PMINUB, PADDB, PSUBB and PANDN, whose two-operand forms work in a scratch register
  when the result replaces the second operand of one that does not commute; byte equality now goes through the
  same function. `lib/hyperloglog/native.shen` has two functions, and the module now loads `native`:
  `max-bytes!`, a merge of dense registers 16 at a time, and `insert-run`, which puts a run of cells into the
  sparse table, probing as the typed code did, when the table has room for all of them, which the typed code
  checks; it also refills a table that grows. Median of seven alternating runs of the test's `bench`, ns a key:
  from an empty sparse sketch, prehashed 20.3 and 11.4, packed keys 26.8 and 18.4, views, which go in one at a
  time and gain only in growth, 44.1 and 37.3; dense rows unchanged; a merge of dense sketches at precision 14,
  21.8 µs and 0.58. Most of what remains of a sparse insert is probing a table up to three quarters full. On
  x86-64 under Rosetta the suite passes, a merge takes 0.65 µs and a prehashed sparse insert 18.5 ns. The
  fuzzer of code objects, with the five among its seeds, found no crash in 2,000 cases.
