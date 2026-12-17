# Native byte operations

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

- **Keep the handwritten byte loops and generated table kernels**
  (2026-12-17, Apple M3 Max, macOS arm64 and x86-64 under Rosetta,
  after sharing native operand expansion). Tried typed tail recursion,
  a word-at-a-time search and two experimental operations emitting the
  existing vector instructions for a byte match mask and a maximum of
  two blocks. The scalar loops did keep numbers in registers. Loading
  Bytes on its own now needed Numbers, taking 25.3 ms against 19.6 ms
  on arm64. Even converting only ASCII lowercase cost 25.0 ms.

  Median arm64 times over eight rounds for 2,200 searches ending at
  the last of 8,192 bytes were 0.86 ms as written, 9.00 scalar, 2.96
  over words, 3.45 calling a vector helper and 1.21 emitting its
  instructions directly. The handwritten loop splats the needle once.
  The scalar and word loops can also miss a bounds error. With eight
  readable bytes and an end of 16, a match at zero returns before the
  failing read. The existing loop checks all 16 on its first load.

  The direct vector maximum matched the standalone loop. In 8,500
  dense HyperLogLog merges it took 7.97 ms against 2.50 on arm64,
  15.64 against 2.99 under Rosetta. Inlined into `merge!`, the loop
  used slots 6 and 5, while `choose_cached_memory` cached 12 and 13.
  Suppressing that inline alone restored 2.51 and 2.99 ms in ten
  further rounds. A special rule for this call would cost more
  machinery than keeping the seven-line loop.

  Datalog's keyed table builder can generate typed definitions in
  memory. Building for two, four and eight columns took 1.23 ms
  against 0.20 in ten arm64 pairs. The typed hash and probe loops kept
  wrapping words unboxed but checked fixnum indexing and used more
  registers. Populating a four-column table 3,500 times took 4.30 ms
  against 3.21. All table words matched an independent calculation.
  No migration or new instruction retained.

- **Share operand expansion in the native assembler** (2026-12-17,
  Apple M3 Max, macOS arm64, against the assembler at v0.20 on the
  runtime with the shared call decoder). An expanded operand already
  says whether it needs a temporary. If it brings instructions, hold
  its result while expanding the other operand. Otherwise the other
  operand can use the same temporary number. Words, doubles and vectors
  now follow that rule together. Slot and register discovery also use
  the same walk over instruction roles. The independent checker stays
  unchanged.

  Tried a flat assembler on the bodies of `bytes.find`,
  `hyperloglog.max-bytes!` and Datalog's generated rehash. Their 38
  lines, including the headers, became 99 instructions. In ten rotating
  rounds, assembling the three 350 times went from 17.2 ms to 12.5 ms
  with named registers and 6.0 ms with explicit register numbers. The
  latter also makes the writer distinguish constants from register
  numbers. Neither accepts existing programs. Kept the syntax and
  removed 51 lines of library code without changing callers.

  In 16 alternating pairs the shared version took 16.1 against 17.2 ms
  for the same construction workload. Checking and installing as well,
  140 times, took 10.5 against 11.0 ms. Loading just the module used
  8,113 against 8,465 KB of peak heap with no collections. The assembled
  forms matched across 6,194 installations including repeats, and the
  normalized SLJIT output matched for 134 bodies. Small differences
  in the isolated loops depended on layout. Across eight placements,
  scanning 8 KB 110,000 times took 47.18 against 47.03 ms and merging
  8 KB took 32.36 against 32.43 ms.

- **One module for the byte loops the libraries each wrote** (2026-11-21, Apple M3 Max, against main before it).
  `lib/bytes.shen` holds what curl, HTTP, Git, JSON and fs had copies of: finding a byte (three copies), skipping
  blanks from either end (three), lowercasing (three), hexadecimal (two) and decimal digits (two), as native code
  that does a whole range in one call and gives a fixnum, a string or its storage, so that nothing is boxed. Tests
  of a byte against a list, such as HTTP's for a token, became `bytes.span` over a class: 32 bytes, a bit for each
  byte. A call costs about 4 ns, as a call of the loop in Shen does, and the native loop scans a byte in about 0.5
  ns against 1.0, so short ranges gain little and long ones about half. In their callers, median of five
  alternating runs: `http.parse-request` of a ten-field head 3.75 and 2.30 µs, `shen-git log` on this repository,
  386 commits, 40.6 and 32.4 ms, `status` 44.8 and 41.3, `ls-tree -r` 27.4 and 26.6, and `json.parse` of 403 KB
  of strings with escapes 2.29 and 2.08 ms.
- **A class first lived in a global**, set when the library loaded, and the HTTP listener's handlers then failed
  without a word: an isolate starts with its globals unbound. A class written with constants is now made as the code
  is read, by a macro, into a string constant of the code, which every isolate has; a test checks it in one.
- **The price of loading `native`.** `http.read-request`, which parses as bytes arrive, gained only in validation and
  lowercasing, and took 8.15 µs a head against 7.70: the module adds about 300 KB of live heap, mostly pairs, which
  each collection copies, here 0.15 ms more of 0.8. Loading `native` into the earlier build alone made it 8.4,
  and loading `json` instead 8.8. Every library costs this, in proportion to what it keeps; native code assembled
  ahead, installed without `native`, would avoid it for this module, at the cost of generated code to keep. It was
  the KLambda the kernel keeps for `ps`, which libraries no longer keep: see "Libraries keep no KLambda" under
  Modules and typed programs.
- **Vector registers, and `bytes.find` 16 bytes at a time** (2026-11-21, Apple M3 Max, against main before it).
  Native code has 16 registers of 16 bytes, loads and stores checked as one access of 16 bytes, `splat`, bytewise
  `v=`, `vand`, `vor` and `vxor`, `vmask`, the word of each byte's top bit, and `ctz` and `clz` on words. They are
  the machine's float registers, shared: code using vectors gives up to half of them to the vectors used most, and
  the rest wait in 16 bytes of the native frame each. SLJIT's portable SIMD calls emit all but byte equality, which
  is CMEQ on arm64 and PCMPEQB on x86-64. `bytes.find` reads 16 bytes a step, and a range's last 16 once more at the
  end, which covers what is left over. A call took 9.5 ns at 8 bytes against 9.3, 5.9 at 32 against 22.1, and 216
  at 4,096 against 2,196, 0.05 ns a byte; on x86-64 under Rosetta, 256 at 4,096. In its callers, median of five
  alternating runs: `shen-git diff` of four large files 54.3 and 52.0 ms, `json.parse` of strings with escapes 1.85
  and 1.71, `http.parse-request` 2.31 and 2.26 µs; `shen-git log` and `status`, plain JSON and `http.read-request`
  moved within their noise, as their ranges are short. The fuzzer of code objects, now with vector code among its
  seeds, found no crash in 2,000 cases, and the native and bytes suites pass on x86-64 under Rosetta, with SLJIT's
  argument checks.
- **`bytes.span` 16 bytes at a time, by nibble tables** (2026-11-21, Apple M3 Max, against main before vectors).
  Two more vector operations, `vshr`, each byte shifted right by a constant, and `vlookup`, 16 lanes picked from
  a table of 16, 0 from index 16 up: USHR and TBL on arm64; on x86-64, PSRLW and a mask, and PSHUFB after adding
  112 with saturation to each index, so that both give 0 at the same indices. A class is now 96 bytes: its bitmap,
  two tables by a byte's low four bits whose bits say which high four go with them, and the bit of each high four.
  A run took 0.065 ns a byte on long input against 0.75, and a grammar's loop over a class the same, as it calls
  `span`. A grammar gives `span` its input's end, which lies far beyond most runs: with the vectors set up for any
  range of 16 or more, JSON of 60,000 strings of 4 bytes took 2.90 ms against 2.47. Testing the first 8 bytes one
  at a time first made that 2.52, and long runs pay about 6 ns for it. Moving the vector part to a function of its
  own, which `span` tail called, cost a long range 3 ns and saved a short one nothing. Median of five alternating
  runs, against main before the first step: `json.parse` of 657 KB of plain strings 2.54 and 2.33 ms, of 3,000
  strings of 200 bytes 0.68 and 0.24, of strings with escapes 1.86 and 1.69; `http.parse-request` 2.33 and 2.04 µs;
  `shen-git diff` 53.6 and 51.7 ms, `log` 33.0 and 32.1. `http.read-request` took 7.85 and 8.06 µs, as after the
  first step: its runs are short, and no cost a call could be found to account for it.
- **Kept memory at two widths** (2026-11-21, Apple M3 Max, against main before vectors). Of `http.read-request`'s
  loss, the new JIT with the old `bytes` showed none, 7.51 µs against 7.46, so it was in the library. `span` and
  `find` read their memory both a byte and 16 bytes at a time, and memory reached at two widths kept lengths, not
  limits, so every byte of their one-at-a-time loops went through the full check. Memory reached at byte indices of
  several widths now keeps the narrowest's limit, and a wider access compares its last byte with it too, which
  cannot wrap, as the first comparison holds the index below the length. A run of `span` from a grammar, with the
  input's end far beyond, took 5.2 ns at 2 bytes against 5.8 before vectors, 9.8 at 12 against 13.0, and 17.6 at
  128 against 104.5. Median of five runs: `json.parse` of 3,000 strings of 200 bytes 0.70 and 0.25 ms, of plain
  strings 2.60 and 2.39, with escapes 1.90 and 1.68; `http.parse-request` 2.38 and 2.02 µs; `shen-git diff` 56.1
  and 54.2 ms. `http.read-request` took 7.98 and 8.17 µs, and 8.04 and 8.06, 8.06 and 8.11, and 8.16 and 8.27 with
  the code shifted by 0, 12 and 30 unrelated definitions first: within what where the code lies moves it.
  JSON of 60,000 strings of 4 bytes took 2.52 and 2.56.
- **Grammar loops over a class as one `bytes.span`** (2026-11-21, Apple M3 Max, against main before it). A
  repetition of a byte class alone, as `(+ <tchar>)` and JSON's `(+ <plain>)` are, already ran as one loop testing a
  table of the 256 bytes, at 1.58 ns a byte. A loop whose code is only that now compiles, at its first call, to one
  `bytes.span` over the class, at 0.75; its streaming variant spans what has arrived, refills, and goes on. The
  class is taken from the loop's own code, so a class defined again later is not seen there, as before. Median of
  five alternating runs: `json.parse` of 657 KB of plain strings 2.92 and 2.55 ms, and of 403 KB with escapes 2.09
  and 1.87; `http.read-request` 8.22 and 7.99 µs; `http.parse-request`, which reads its fields without loops,
  2.35 and 2.34. Grammars now load `bytes`, and so `native`.
