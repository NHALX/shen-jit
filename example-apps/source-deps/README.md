# Source facts in Datalog

Use [Datalog](../../docs/datalog.md) to match C calls with definitions and trace them in either
direction. Input and output are newline-delimited JSON (NDJSON). The analyser uses the
[I/O](../../docs/io.md) and [filesystem](../../docs/fs.md) libraries to read facts and replace a completed report.

## Run a report

Start with [the extractor's directory example](../../example-apps/source-facts/README.md#extract-a-directory)
or an existing `facts.ndjson`. From the checkout or source tarball root, run

```sh
make fs
build/shen-jit script example-apps/source-deps/main.shen facts.ndjson report.ndjson
```

The first line of `report.ndjson` is a summary. Check `excluded_files` before interpreting
the graph. A file with a syntax error contributes no functions or edges.

Only the extractor needs Tree-sitter and a grammar. For analysis from a binary archive, use
`./shen-jit` and build the filesystem adapter with
`sh lib/build-fs.sh lib/shen-fs.so` (`.dll` on Windows). Input facts can come from another machine.

To run several queries without loading the Shen sources each time, build a closed executable.
The builder prepares both the matching rules and the graph traversal rules. The facts still come from each input file.

```sh
build/shen-jit build example-apps/source-deps/source-deps.shenmod --closed -o source-deps
./source-deps facts.ndjson report.ndjson
```

For use outside the project, put `shen-fs.so` (`.dll` on Windows) beside the executable or in
a `lib/` directory beside it. The loader also searches `build/`, `lib/` and the current directory.

## Questions and matching

```text
source-deps FACTS OUTPUT
source-deps FACTS OUTPUT --reach FILE NAME [BYTE]
source-deps FACTS OUTPUT --impact FILE NAME [BYTE]
source-deps FACTS OUTPUT --batch QUERIES [--workers COUNT]
```

Use the exact `path` from the facts as `FILE`. The analyser treats it as a label and never
reopens the file. Choose a function by `NAME` and, if there are several definitions with that
name in the file, its starting byte in decimal. An ambiguous or missing selector leaves the
previous output intact.

For the `tests/bench` export, run these from the extraction directory. The first report
includes `next_word` among the functions `next_float` reaches. The second includes `next_float` among
the functions that depend on `next_word`. If the path in your export differs, copy it from the
`file` record for `trace.c`.

```sh
./source-deps facts.ndjson reach.ndjson --reach "$PWD/tests/bench/trace.c" next_float
./source-deps facts.ndjson impact.ndjson --impact "$PWD/tests/bench/trace.c" next_word
```

Matching is a **syntactic policy**, recorded in each report:

1. A version 2 call identifies its enclosing definition by file, name and `container_byte`, even when
   that name occurs twice. Unscoped calls become `unowned_call` records. A named caller referring to
   a missing or differently named definition is malformed input and aborts the analysis.
2. Prefer a unique target definition in the caller's file, with `internal` or `external` linkage.
   Multiple definitions there are ambiguous; a unique `unknown` target remains unresolved.
3. With no same-file target, consider only `external` definitions with that name across usable input.
   Multiple candidates are `ambiguous_call`; no candidate is `unresolved_call`. Private or unknown
   definitions never become cross-file candidates.

Old, unversioned exports are accepted as version 1. Their callers use a unique same-file enclosing
name; missing or ambiguous owners become `unowned_call`. Their definitions carry `legacy` linkage
and remain eligible for local and cross-file matching because visibility was not exported.
The summary counts `legacy_files` so this weaker policy stays visible. Different files may use
different schema versions.

Configured version 3 exports represent preprocessed translation units and carry file-scope function
declarations. Their matching policy is `caller-id-local-then-declared-external`: a cross-unit match
also requires an external declaration of that name preceding the call in the caller's preprocessed
input. A late, internal or missing declaration blocks the global guess. Same-unit candidates still
take precedence. These are name/declaration checks, without C type compatibility or block scope.
See [configured extraction](../../example-apps/source-facts/README.md#configured-translation-units)
for database requirements and toolchain limits.

The reader rejects mixed raw/configured exports and different configuration labels in one input.
Version 3 paths identify translation units; coordinates include expanded headers and refer to
preprocessed text. `context` records expose each unit's configuration and coordinate system.
Included header definitions remain separate in each unit; raw scans retain physical-file identities.

Files marked `syntax_error: true` are excluded as a whole and listed as `excluded_file`. Their
definitions do not become candidates. This avoids treating a partial parse as complete input.
An unresolved name might be external, excluded, indirect or missing from the export; it is not
automatically classified as an external C symbol.

The exporter supplies conservative linkage hints, including inherited static prototypes. The policy
does not implement full C linkage, preprocessing, local variable shadowing, indirect calls or
nested-function scope. In particular, "global" in a diagnostic means eligible names across the fact
input. Inspect linkage and ambiguous/unresolved/excluded records when interpreting a result.

`--reach` follows outgoing matched calls; `--impact` follows them backwards to callers. Both mean
one or more edges: the selected function appears in its own answers only if a cycle reaches it.
Each ordinary query evaluates one selected root/direction. A default report never computes an all-pairs
transitive closure.

## Batch queries

Match calls once with the existing Datalog rules, export the matched graph to
forward/reverse integer adjacency indexes, then run independent queries:

```sh
./source-deps facts.ndjson report.ndjson --batch queries.ndjson
./source-deps facts.ndjson report.ndjson --batch queries.ndjson --workers 4
```

The queries run in turn by default (`--workers 0`), and with `--workers N`, from 1 to 64, in at most that many
[isolates](../../docs/isolates.md), through `parallel.map`. Parallel execution is explicit; there is no
automatic threshold.

The query file is NDJSON, in the desired answer order:

```json
{"mode":"reach","file":"a.c","name":"main"}
{"mode":"impact","file":"b.c","name":"helper","definition_byte":123}
```

Selectors use the same validation and full function identity as ordinary
queries. All selectors must resolve before output replacement starts. A batch
report contains the ordinary graph records, then a `query` record and sorted
answers per selector; query and answer records add zero-based `query_index`.
Repeated queries are preserved. Empty query lists and empty runs of queries are
valid. Reach/impact still mean one or more edges, including the root only when
a cycle reaches it. A query line that is not JSON is reported at its byte in
the file.

The program that runs the batch owns matching, names and result assembly. It shares the graph once, so that every
isolate reads it by pointer, and each runs the same BFS as the sequential path, with its own visited set and queue,
for a run of the queries, and sends back the IDs it reached. The program keeps these sorted IDs packed
as 32-bit integers and looks up each function as it writes the report.

Query input is at most 1 MiB and 4096 selectors, with at most 64 KiB per nonblank line; the graph is at most 64 MiB.
Report limits still apply.

## Reports and input validation

Output is NDJSON, with a `summary`, then deterministically sorted `excluded_file`, `function`,
`edge`, `file_edge`, `resolved_call`, `unresolved_call`, `ambiguous_call` and `unowned_call` records.
A query adds a `query` record and sorted `reach` or `impact` answers. Edges are sets: repeated calls
at different sites produce separate call records but one graph edge. Function objects have `file`,
`name` and `definition_byte`. Function records also expose `linkage` (`internal`, `external`, `unknown`
or `legacy`); site objects retain byte ranges and zero-based byte row/column positions. The summary's
`matching` value is `caller-id-local-then-visible-name` for raw input. `configured_units` and
`input_declarations` count build context. Unresolved calls include `reason`: `missing-target`,
`unknown-scope` or `missing-external-declaration`.

New exports also produce `parse` and `parse_diagnostic` records before graph records. They identify
the parser profile, normalization/ignored-capture counts and total parse errors, with at most eight
error/missing-token samples per file. Each sample has a site, node kind and bounded ASCII-escaped
excerpt in the export's coordinate system. Join these with `excluded_file` records to see why a unit
was excluded. The summary counts `parse_metadata_files` and distinct `diagnostic_samples`; older
exports without this optional metadata still work. Unowned calls distinguish `outside-function`
from `missing-or-ambiguous-owner` rather than presenting header expressions as graph edges.

The reader accepts both configured parser profiles. Reports for `c-facts-v2` include
`static_assertions` and `thread_locals` alongside the original three normalization counts.
Reports for `c-facts-v1` and raw `c` inputs retain their original fields.

The reader validates the extractor's exact record fields, integer ranges, text, source ranges,
definition/container agreement, versioned linkage/caller fields and per-file syntax flags. Each file
record must precede its sites. Named version 2/3 caller references are validated against all raw
definitions, including syntax-error files, before output begins. Unsupported schema versions fail.
Duplicate file records and conflicting records at one site are rejected, preventing accidental
merging of two snapshots of a file. Identical repeated site records deduplicate. Blank lines,
CRLF and a final record without LF are accepted. A malformed JSON value, invalid UTF-8 or an I/O
failure aborts the whole operation; partial input is never published as a successful analysis.

The default input limits match the extractor: 64 MiB, 100000 records, 10000 files and 64 KiB per
line before LF. Fields used by Datalog must fit nonnegative signed 32-bit integers. A 16 KiB reader
and bounded line builder avoid retaining the encoded input file. Identical path/name strings are shared;
the retained facts and database grow with the graph. This is not a constant-memory graph engine.

Reports use a 4 KiB writer, at most 1 MiB per encoded record, 300000 records and 64 MiB total.
Input closes before analysis/output. Output is replaced only after encoding, writing and closing
succeed; failures leave an existing destination intact. Replacement does not promise crash durability.
Diagnostics return exit status 2. There is no solver timeout or incremental update protocol in this app.

## Implementation and checks

[`source-deps.shenmod`](source-deps.shenmod) lists the files in load order. `model.shen` declares
the Datalog relations and matching rules. `read.shen` validates the input, and `report.shen` writes
the graph shared by single and batch reports. `batch-graph.shen` implements the graph walk,
`batch.shen` runs and reports the queries, and `command.shen` supplies the CLI.

```sh
sh example-apps/source-deps/test.sh build/shen-jit
make test-datalog
make test-tree-sitter
```

The first two check the model against the naive evaluator, independent Python name matching/BFS,
chunk splits, limits, ambiguous names, private/unknown linkage, exact caller identities, cycles,
mixed/legacy exports, failed replacement, Unicode paths, saved executables and images/GC. Static builds
run the managed reader/model checks and explicitly skip file operations. The Tree-sitter suite also
checks real C linkage hints, inherited static prototypes, declarators, compiler configurations,
preprocessed coordinates, declaration guards and graph queries.
