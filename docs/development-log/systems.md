# Framing, subprocesses, source analysis and the filesystem

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Binary framing and socket endpoints (2026-11-07, M3 Max, macOS arm64)

- Added `lib/frame.shen`: a two-byte tag and four-byte payload length, both big-endian, over the
  existing I/O reader. Decode the header once, reject the length before allocating a payload, then
  fill it across short reads. The reader's one bounded queue preserves following frames. Returned
  payloads own their bytes. Clean EOF is allowed only between frames; errors and EOF are terminal,
  and transport errors keep their native details with progress measured within the current frame.
- Added `lib/io-socket.shen` above the existing integer socket API. Adoption transfers ownership of
  an already connected, configured socket; it does not add a new connection/listener framework or
  alter that API. Native send/recv stay nonblocking with the VM lock held, and existing poll FFI
  calls wait in 100 ms slices with the lock released. Native error codes are captured before cleanup,
  through WSAGetLastError on Windows. Existing pointer invalidation protects saved socket identities.
- Write shutdown first drains the writer. Failure retains the pending suffix and leaves the write
  direction open; success detaches the drained writer and still permits reading a response. Explicit
  close remembers its result. Raw integer aliases remain outside this ownership protocol. There is
  no deadline/cancellation option, descriptor-inheritance change or concurrent-close protocol yet.
- `tools/frame-echo.shen` is the first complete connection handler over these pieces: echo each bounded
  frame, flush before accepting another, return a message count at EOF, and close on malformed input.
  Loopback tests send a 1 MiB frame and an empty message without waiting for EOF. This is a concrete
  framing workload, not a general parser compiler or a throughput improvement claim.
- The new checks pass: 51 framing cases, 33 loopback/ownership cases, a typed client, 3 managed
  image/GC/type checks and 2 socket image/GC checks. Framing covers every split and truncation point;
  native tests cover large transfers, half-close, failed flush, native errors and stale identities.
  The independent Python TCP oracle passes 3 binary wire cases using its own struct encoder/decoder.
- The full fast tier, guide rendering, examples, page links and publication scan pass. CI's existing
  `test-io` target includes the new suites, with native socket cases explicitly skipped on static
  builds. API references live on their own framing and socket pages linked from the guide.

## Child processes and bounded pipelines (2026-11-08, M3 Max, macOS and Linux arm64)

- Added optional process libraries over our own I/O, with explicit executable/arguments, child
  environment and cwd, owned handles, status, bounded capture, streaming and pipelines. There was
  no earlier subprocess library to compare against; these checks establish behavior and storage
  bounds, rather than a throughput improvement. No shell is inserted. Shen owns orchestration,
  quotas, deadlines, cancellation and cleanup; a public-C-API adapter owns platform structures.
- One Shen pump feeds stdin and drains all outputs, using nonblocking parent pipe ends and finite
  waits that release the VM lock. Windows uses named byte pipes in nonblocking wait mode, with
  blocking child ends. This needs neither per-stream threads/channels nor a new scheduler. Short
  sink writes retain the current suffix and apply backpressure without another output queue.
- Spawn allocates the managed child, endpoint wrappers, success result and pipeline registry node
  before starting the OS child. POSIX reserves the leader PID with `waitid(WNOWAIT)` until close,
  so group cleanup cannot target a reused identifier. Cleanup escalates even when its budget expires
  before the requested grace period. macOS reports EPERM when signaling a group containing only
  zombies; a bounded native process snapshot distinguishes that case from a live permission failure.
- POSIX uses spawn file actions and explicit signal defaults/masks. Linux runtime files and library
  sockets now acquire close-on-exec atomically. Older glibc closes a descriptor snapshot where its
  newer close-from spawn action is unavailable; arbitrary foreign-library descriptors must honor
  close-on-exec too. Windows uses strict Unicode paths, CRT argument quoting, explicit inherited
  handles and atomic job assignment. Its adapter needs a published job-list constant missing from
  older MinGW headers. Cross-compilation also caught a DWORD conditional turning pipe retry -1
  into 4294967295; both conditional arms now have the intended signed type.
- The subprocess suite passes 140 checks on macOS and Linux arm64 with gcc 10, including independent
  argument/binary oracles, simultaneous full stdout/stderr, cancellation, inherited descriptors,
  descendants holding pipes open, partial pipeline startup, types, saved images and concurrent GC.
  Streaming 8 MiB and 64 MiB under a 16 MiB heap cap retains about 2455 KiB on macOS. Holding the
  first sink write lets the child produce only 69632 bytes of an 8 MiB output before it blocks.
  These are bounded-storage checks under the available host load, not timing benchmarks.
- `tools/process-filter.shen` runs a real file filter and publishes output through filesystem
  replacement only after successful I/O and exit status. A 2 MiB binary filter passes under the
  same heap cap; a child that writes output then exits 17 preserves the original destination.
- The fast tier and ASan/UBSan pass on macOS. Linux static builds pass 40 pure checks and explicitly
  skip native work before compiling fixtures. The Windows adapter and Unicode child cross-compile
  with MinGW gcc 10.2; Windows execution awaits CI. The reference has its own guide page, executable
  examples and release-package coverage.
- Cleanup read its budget twice a round: once to decide whether to force, and again to give up. A
  budget that expired between the two readings gave up after SIGTERM alone, and a child ignoring it
  kept running; `make test-process` failed so once in seven runs. With 40 to 64 busy processes
  beside it, 2 of 1500 cancellations with a 1 ms budget left the child running a second later. Now
  one reading decides both, so it forces before it gives up: none of 900 failed, under the same
  load. A test with a clock that advances at each reading puts the expiry between each pair in turn;
  without the fix it fails for two of its six budgets.
- **2026-11-10, found by a review of the process and filesystem libraries:** run and pipeline first
  called the cancel option in the pump, after the child had started, so a value that was not a frozen
  boolean, such as `1`, started a child, which cleanup then terminated, and returned `[error Error
  Partial]`. Now they ask it once before starting anything: such a value raises, as other bad
  arguments do, and a cancellation already requested returns `[error Error]` without a child.
  Three checks in `tests/process.shen` failed before.

## Windows command-line encoding (2026-11-08, macOS checks and Windows CI)

- The native source-dependency CLI exposes a runtime boundary bug: Windows' narrow CRT argument
  list turns the fixture's Unicode data filename into `facts ?.ndjson` before our UTF-8 I/O sees it.
  Parser/profile/reference checks already pass on Windows; the saved program cannot open that
  corrupted name. The input fixture stays Unicode rather than weakening the test to ASCII.
- The Windows executable now uses the wide CRT entry point and converts each UTF-16 argument to
  UTF-8 with checked allocations and cleanup on failure/normal return. The Makefile selects the
  wide startup only for the runtime executable; test binaries retain their own entry points.
  Scripts and saved programs share the same conversion. POSIX keeps its existing byte arguments.
- Added direct script/saved-program regressions for a Greek character, a supplementary Unicode
  scalar and an empty argument. The source-dependency driver also exercises Unicode data paths in
  both launch forms. Core/library checks pass on macOS; the CI matrix checks native Windows behavior.

## Source-analysis stabilization (2026-11-08, M3 Max, macOS and Linux arm64)

- Rebased the three source-analysis commits onto the current runtime/CI changes, including process
  timeout cleanup and the core/library test split. Kept the batch application scope fixed: existing
  raw/configured exports, graph/reach/impact queries and explicit partial coverage. The new code
  remains Shen over the existing libraries; there are no new runtime primitives or native adapters.
- The C grammar rejects SDK nullability qualifiers, some GNU attributes and block-pointer types.
  Added the explicit `c-facts-v1` parser profile for configured units: a bounded byte scanner blanks
  attribute groups and three nullability qualifiers and substitutes pointer syntax for block-pointer
  declarators. It preserves byte positions, line breaks, literals, comments, directives, XOR and
  block expressions. Only a private parser input changes; compiler arguments/output stay original.
  Exports/reports count each normalization category. Annotation semantics remain outside the model.
- File records carry total parser errors/missing tokens, at most eight located samples with bounded
  ASCII-escaped excerpts, and counts of annotation/preprocessor captures omitted from executable-call
  facts. Reports preserve this metadata across machines and distinguish outside-function captures
  from missing/ambiguous legacy owners. Older exports without metadata remain accepted. Strict
  shape/range/count validation and existing publication/output bounds apply to the new fields.
- The complete twelve-unit macOS runtime audit improves from eleven exclusions/no usable functions
  to zero exclusions, 3689 functions and 2404 edges; all 98 compiler-emitted global function symbols
  are represented. Only one outside-function capture remains. Linux/GCC 12 reports 674 functions,
  1073 edges and four excluded units, with all 51 compiled global function symbols in usable units
  represented. Its exclusions now expose GNU `__const` vector parameters, `__signed__` aliases and
  unnamed bitfields with locations/excerpts. Broader grammar/semantic coverage remains separate work.
- A checked-in reference driver derives actual Make compilation commands, checks the graph against
  an independent oracle, compiles each usable unit and compares global symbols. The ordinary suite
  requires heap/reader/dictionary units to parse without exclusions; `--all` additionally audits the
  remaining units with explicit diagnostics. This avoids making future SDK coverage implicit.
- 224 application checks and 152 Tree-sitter/application checks pass on macOS and Linux, including
  27 configured compiler-byte/behavior/profile/diagnostic checks and the three reference checks.
  Static Linux passes 158 managed application checks and 26 binding checks with the compiler disabled,
  skipping native work before adapter compilation. The 1000-function chain still fits a 32 MiB heap
  cap, leaving 5290 KiB live. Saved-model collection at every allocation also passes; it now follows
  the test split's `TEST_GC_STRESS=1` contract and is included in `test-lib-stress`. Core/library tiers,
  source/binary package checks, guide and the publication scan pass. The CI matrix includes Windows.
- The first Windows CI attempt reaches the source graph assertions successfully, then Python's
  CP1252 stdout rejects a Unicode arrow in the status label. The label now uses ASCII; facts and
  filesystem paths retain UTF-8 handling. This is a test-console fix rather than a data-format change.
- Windows passes the functional suites but the saved-model reload reaches its 120-second limit
  with a collection at every allocation. It saved the entire regression suite and reran the full
  matching model under stress. A dedicated three-function cycle now saves the parsed facts, matching
  database and recursive walker, with update plans warmed before saving. Normal reload updates both
  models; every-allocation reload checks both saved states and updates the small native walker.
  The focused image check takes about 16 seconds on the M3 Max, with the same 120-second guard.

## Configured C translation units (2026-11-08, M3 Max, macOS and Linux arm64)

- Added an optional compilation-database mode to the source-fact application. Shen validates argv
  arrays, preserves preprocessing flags/order, cwd and source spelling, strips compilation and
  dependency outputs, and runs GCC/Clang preprocessing through the bounded subprocess library.
  Shell command strings, response files, wrappers and unsupported driver escapes fail explicitly.
  The compiler inherits the environment; a caller's configuration label is not a build fingerprint.
  Raw scans load no subprocess libraries. There are no new C adapters or runtime changes.
- Schema version 3 records effective commands, a configuration label and preprocessed coordinates.
  Each translation unit owns included definitions and file-scope function declarations. Datalog
  requires a preceding external declaration before a cross-unit name match; late, internal or absent
  declarations cannot authorize a guess. Unresolved records explain missing targets, unknown scope
  or missing external declarations. Mixed raw/configured inputs and different labels are rejected.
  These remain syntactic checks: types, variable/block scope, inline/linker rules and source mapping
  are outside this implementation. Byte offsets never claim to index the original source file.
- Input has at most 1000 commands in 8 MiB, 256 original arguments, 4096 bytes per argument and
  32 KiB encoded effective argv per command. Sequential compiler capture has 8 MiB stdout, 64 KiB
  stderr, 30 seconds per child and a five-minute batch compiler-phase budget. Expanded units needed
  an explicit 1048576-node/128 MiB serialized-result budget: the original 262144-node raw-file cap
  rejected the runtime's expanded hash implementation. Fact/output limits remain unchanged.
- A database from the runtime's 12 object-compilation commands on Debian Bookworm/GCC 12 produces
  20279 records: 5490 definitions, 4188 declarations and 10589 syntactic calls. Four erroneous units
  are excluded, leaving 673 functions and 1070 edges. All 51 global function symbols emitted by the
  compiler in usable units have exported definitions. This is partial coverage, not proof of every
  edge or declaration: 513 unscoped captures include header syntax that is not an executable call.
  The macOS database produces 22560 records but SDK extensions, including nullability annotations,
  make 11 units erroneous and leave no usable functions. Automatic annotation stripping was not
  added; explicit exclusion exposes this grammar limit instead of silently changing the build.
- The application passes 199 checks on macOS (133 managed plus 66 native/GC checks); Linux passes
  the native application checks and all 133 managed checks, also with the static compiler disabled
  to verify the native skip. Twenty-two configured-project checks pass with Clang and GCC: both
  configurations agree with independent preprocessed bytes and compiled behavior, prototype/pointer
  classification, declaration guards, argument fidelity, output preservation, late failure and
  output quotas. The Tree-sitter suite totals 143 checks. The full fast tier, guide rendering,
  publication scan and source/binary package checks pass. Windows execution remains for CI.

## Caller identity and linkage hints (2026-11-08, M3 Max, macOS)

- Extended the C source export to schema version 2: exact enclosing-definition name offsets and
  conservative internal/external/unknown linkage hints. Static prototypes, including multiple and
  pointer/parenthesized declarators, can mark a later unqualified or extern definition internal.
  The scan honors static hints across preprocessor branches and declaration order, which can exclude
  valid cross-file matches in mutually exclusive configurations. Nested definitions remain unknown;
  this is deliberately smaller than a C preprocessor, scope resolver or compiler frontend.
- Datalog uses exact caller identity, excludes private/unknown cross-file targets and leaves unknown
  local targets unresolved. Invalid caller references abort before output replacement, including
  references in syntax-error files. Legacy exports retain name-based ownership and eligibility,
  exposed by the summary's legacy-file count and each function's linkage. An optional definition byte
  selects duplicate file/name roots for reachability or impact.
- Compared the same 20-file runtime export and 5361 records with the previous name-only policy:
  749 edges become 455. All 294 removed edges pointed to private definitions in other files.
  Unowned calls fall from 14 to zero, matched calls from 1379 to 740, and unresolved calls rise
  from 404 to 1057; the same five syntax-error files remain excluded. This is a correction to the
  syntactic policy, not evidence of complete semantic coverage. The 1000-function/999-edge version 2
  chain still fits a 32 MiB heap cap and leaves 5201 KiB live after collection, versus 5070 KiB for
  the earlier format. The real runtime report also fits that cap. No throughput claim is made.
- The application passes 169 checks: 103 managed reader/model checks, independent Python graph/BFS
  oracles, mixed/legacy formats, exact callers, visibility, invalid-reference rollback, byte selectors,
  executables, the bounded chain and images/GC. The Tree-sitter suite adds six checks with real C
  prototypes, private duplicate names, nested functions and preprocessor-branch callers. All 121
  Tree-sitter checks pass. The fast tier, guide, publication scan and release-package checks pass;
  Windows execution remains for CI.

## Source facts in Datalog (2026-11-08, M3 Max, macOS and Linux arm64)

- Added `example-apps/source-deps/`, a complete Shen application reading the Tree-sitter export through
  our I/O/JSON libraries. It validates bounded NDJSON one record at a time, shares canonical paths/names,
  deduplicates identical sites and rejects inconsistent ranges/flags, duplicate file headers and
  conflicting site records. Input closes before analysis; output uses bounded buffering and filesystem
  replacement only after successful encoding, writes and close. No runtime or C changes were needed.
- Function identity keeps file, name and definition byte. Datalog counts candidates, matches a unique
  same-file target before a unique name across the input, and retains unresolved, ambiguous and
  unowned calls explicitly. Syntax-error files are excluded as a whole. These are syntactic matches,
  without C linkage/preprocessing or symbol resolution. Reports expose that policy rather than
  classifying every missing target as an external function.
- Reachability and reverse impact use a separate Datalog program with one root/direction. The default
  graph report never materializes all-pairs transitive closure. It emits function/call/file edges and
  diagnostics as bounded NDJSON; databases and validated facts still grow with graph size. A 1000-function,
  999-edge chain, including its 999 reachability answers, passes under a 32 MiB heap cap and leaves
  5070 KiB live after collection on macOS. This is storage evidence, not a throughput improvement claim.
  A real export of 20 runtime files supplies 5361 records: the analyser keeps 252 usable functions and
  749 matched edges, excludes five syntax-error files and reports 404 unresolved, two ambiguous and
  14 unowned calls. Those counts describe the chosen partial/syntactic policy, not compiler coverage.
- The new application passes 97 checks on macOS and Linux arm64, including all model relations against
  the naive evaluator, an independent Python name-matching/BFS oracle, cycles, same-named functions,
  exact chunk boundaries, quotas, malformed input, Unicode paths, saved executables and images/GC.
  Static Linux passes 69 managed checks and skips native work before compilers/Python. The Tree-sitter
  suite adds four complete C-to-facts-to-Datalog checks for graph edges, exclusions, reach and impact.
- The full fast tier, guide rendering/examples, publication scan and release-package checks pass.
  Windows execution is left to CI. The application has its own README, linked from the library pages
  and guide, and can run as a script or saved executable without Tree-sitter at analysis time.

## Tree-sitter batch snapshots (2026-11-08, M3 Max, macOS and Linux arm64)

- Added optional `lib/tree-sitter.shen` and a public-C-API adapter over Tree-sitter 0.25 or later.
  Complete byte views produce managed source/tree snapshots; structural queries add captures referring
  to those nodes. Parsers, trees, queries and cursors are destroyed before returning. This takes the
  batch route without introducing live node aliases, close dependencies or edit versions. Incremental
  parsing, predicate evaluation and a comparison with live wrappers remain separate work.
- Each preorder node has 48 record bytes: parent, first child, next sibling, kind/field IDs, flags,
  byte range and byte row/column coordinates. Captures have 16 bytes plus shared names. Query mapping
  uses an operation-local native hash table of node identities; Shen traversal reads records directly,
  without a foreign call per node. Source and name tables count toward the result payload budget.
  This does not count managed overhead or impose a hard limit on Tree-sitter's parser allocations.
- Managed input ranges are copied before releasing the VM; foreign views first become checked managed
  ranges. Native result conversion roots vectors across allocation and frees buffers on every return,
  including managed allocation failure. Language handles retain reloadable FFI entries, rather than
  pointers in images. Syntax errors/missing nodes stay in the tree, and an explicit ERROR kind handles
  Tree-sitter's out-of-table error symbol. Every query predicate/directive is rejected explicitly,
  since the C matcher does not evaluate them.
- The adapter checks input/query/result/node/capture/match budgets and native monotonic deadlines,
  including upstream progress callbacks. It detects the query engine's active-state overflow rather
  than publishing incomplete matches. Query compilation/destruction are not preemptible; upstream
  allocation failure retains Tree-sitter's abort policy. Pinned optional sources are runtime 0.26.13
  and C grammar 0.24.2, fetched explicitly with archive hashes and their licenses. Ordinary builds
  need neither. The source and installed-runtime build routes use the same adapter.
- The suite passes 111 checks on macOS and Linux arm64 with gcc 10. An independent C client walks
  with child accessors and checks all node fields/captures; Python independently checks coordinates
  and reconstructed links for Unicode/CRLF, malformed and NUL input. Other checks cover exact limits,
  duplicate captures, rejected grammars/predicates, types, foreign storage, timeout during a large
  parse, images and concurrent collection while parsing a 256 KiB comment.
- `example-apps/source-facts/` walks C headers/sources through our filesystem/I/O libraries and writes
  bounded NDJSON with file/error records, definitions, direct calls, containers and ranges. It keeps
  one file snapshot at a time and replaces output only after success. Processing 103 fixture files
  under a 16 MiB heap cap leaves 3032 KiB live on macOS and about 3035 KiB on Linux. A real run over
  19 runtime files produces 5355 records: 504 definitions and 4832 direct calls, with every name range
  independently checked. Five files retain syntax-error flags, so these are syntactic facts rather
  than a complete semantic C dependency graph. No throughput improvement is claimed.
- The fast tier, ASan/UBSan, executable reference examples, guide rendering and release-package checks
  pass on macOS. Static Linux runs 26 pure checks and skips before compilers/dependencies/Python.
  Windows x86-64 cross-compiles with warnings treated as errors; explicitly selecting the Windows API
  version before headers fixes an undeclared `GetTickCount64` return type in old MinGW headers.
  Windows execution awaits CI. The API reference is its own page linked from the guide.

## Filesystem operations (2026-11-08, M3 Max, macOS and Linux arm64)

- Added optional `lib/fs.shen` over our I/O endpoints, with paths, owned metadata, sorted bounded
  listings, a bounded walker, directory creation/removal, temporary files, rename, replacement and
  copying. Shen owns traversal, budgets, temporary-file policy and cleanup. A small adapter uses
  native headers for metadata/directory layouts, Unicode paths and rename operations; it depends
  only on the public C API and the system libraries. No runtime or kernel I/O changes were needed.
- Resolution shares the file module's home-prefix helper, snapshots the home setting once, and
  prepares absolute paths without changing the native cwd. POSIX keeps dot components; Windows
  uses its native full-path API. Metadata keeps exact sizes and seconds/nanoseconds, including
  negative seconds. The adapter copies inputs before releasing the VM lock, closes native directory
  resources before allocating results, and roots values across collection while building lists.
- Listing budgets fail without returning truncated success. Walk budgets count scheduled siblings
  across all directories; traversal skips links/reparse points and supports pruning and early stop.
  This is a changing-tree traversal, without a confinement guarantee against concurrent replacement.
  No-overwrite rename uses native exclusion rather than an existence check; replacement does not
  fall back to a cross-filesystem copy. Linux's optional adapter needs glibc 2.28 for `renameat2`.
- Temporary names use 128 random bits, exclusive creation, 64 collision attempts and the existing
  binary, non-inheritable file backend. Scoped output closes before replacement and preserves primary
  errors, secondary cleanup errors and acknowledged byte counts. Copying uses 64 KiB chunks and a
  total quota. Replacement provides native name semantics, without metadata preservation or crash
  durability. A 20 MiB copy passes byte-for-byte comparison under a 16 MiB heap cap on both platforms;
  this checks bounded storage, rather than claiming a throughput improvement over an earlier version.
- The filesystem suite passes 117 checks on macOS and 118 on Linux arm64 with gcc 10 in Docker,
  including typing, independent metadata/byte oracles, sparse sizes above 32 bits, Unicode paths,
  symlink loops, permission errors, failed cleanup, images and concurrent collection. Linux also
  exercises raw non-UTF-8 names, which the macOS filesystem rejects. The pure checks pass on static
  Linux and explicitly skip native cases before adapter compilation. The Windows x86-64 adapter
  cross-compiles with MinGW gcc 10.2; declaring the Windows version before any headers exposes its
  strict Unicode conversion flags. Windows execution awaits CI.
- The fast tier and ASan/UBSan pass on macOS, with the new adapter instrumented. The copy application
  and adapter build work from an extracted release package. API documentation has its own page,
  linked from the guide and included in source and binary archives.
- **2026-11-10, found by the same review:** `fs.walk` passed its root to `lstat` as given, and POSIX
  follows a link to resolve a trailing slash, so `tree/loop/` walked the linked directory, 6 entries,
  where `tree/loop` visits the link alone. The walk now drops the root's trailing separators, as
  `fs.name` does; a root such as `/` keeps its own. A check in `tests/fs.shen` failed before.
  `fs.lstat` of `link/` still reports the directory, which is what POSIX means by the slash.

## A Shen grammar for Tree-sitter (2026-12-14)

Compared the upstream revision in UPSTREAM.md with the grammar in
`vendor/tree-sitter-shen` on macOS arm64. Used kernel 43.7 sources and
stlib plus the Shen files in lib, tools, example-apps and src
before adding the index. The kernel reader supplied the unexpanded forms. Reading the
extracted definition slices back checked their order, names and contents.

Of 8,887 explicit definitions across 239 files, upstream recognised
1,472 directly. Most were inside `shen.x.namespace` lists. Even after
extracting all definitions and parsing them separately, 167 of 16,090
function and macro rules lost patterns, often after a comment. Comparing
the rule counts alone missed this. Allowing unfinished patterns only
after complete rules removed the ambiguity. The new grammar recognised
every definition and matched the reader's rule contents directly.
Allowing literal bars in the first element and tail slots also fixed
the one syntax error, in stlib's `Strings/regex.shen`.

## Indexing written Shen definitions (2026-12-14)

The optional source index walks the root and package and namespace
bodies in source order, without loading forms or expanding macros.
It emits JSON Lines with the written scope, signature and byte ranges
for a definition and its rules. Keeping repeated names separate avoids
guessing which version is running.

On macOS arm64 the index matched the reader comparison above for all
239 files. Repeating it on the current sources, including the indexer,
gave 8,899 definitions and 16,113 rules in 240 files. Checked the row
and byte column against each original byte range. The Tree-sitter suite
covers CRLF, UTF-8, names repeated across scopes, definitions in data,
literal bars, missing tokens and syntax errors.

## Names and references in the Shen source index (2026-12-14)

Read module descriptors through the port without loading their programs.
Keep namespace interfaces private to the index. Collect definition and
use locations before resolving names so a use can precede the file
that exports it. Follow renamed exports and filter candidates by the
caller's transitive requirements. Numeric operators are system names
when numbers is loaded, including in the indexer itself. Keep those
names local in unrelated modules. A layout field called length looked
like a call to the kernel function until the walk visited just the
expression in a field assignment.

On macOS arm64 the 242 loose files in the kernel, stlib, libraries,
tools, examples and port produced 8,941 definitions and 62,577
reference sites under a 64 MiB Shen heap cap. Of these, 37,286 had
one written candidate and 31 had several. The remainder included
system names, variable calls and computed package externals. On the
unchanged files, qualified names and candidate paths matched an
experimental resolver at 61,798 comparable sites.

Indexing the 94 project descriptors together gave 25,086 single
candidates, including 5,522 across modules. Checked each reference
range against the source in both runs. These are navigation results.
The static index cannot determine runtime dispatch or follow a
module loaded by code.

## Source locations in printed backtraces (2026-12-14)

Tested a separate filter on macOS arm64. A JSON parse failure identified
the definition of json.scan-fail at line 18. Snapshotting the first line
at index time keeps the excerpt and location together even if the file
changes. The runtime and shen-jit.backtrace still deal in names.

Reloading a function from a second file while its first invocation was
active produced one line, `in same (2 times)`. Matching the current binding
would send both frames to the second file. With both files indexed the
filter marks the name ambiguous.

In both open and closed executables, calling hd on a number printed
only the error. Calling shen-jit.backtrace immediately before hd returned
`[sample.inner sample.main]` in both. Automatic trace capture in the main
VM checks for an eval boundary, which a saved entry point need never cross.

For loader integration, the checker's file context ends before evaluation.
Unchecked module loads translate forms directly and plain scripts use
quiet-load. A separate file context would have to cover these paths,
restore the outer context on return or error and exclude unrelated eval.
Record the origin at installation and preserve it through trace capture
before compressing frames. A name can be rebound and identical code can
be reused. Inlined calls would also need the origin of the version inlined.
This can locate a written definition. Locating the expression that failed
would require carrying source positions through expansion and lowering.

## Loader origins (2026-12-14)

With SHEN_JIT_TRACE_SOURCES=1, mark a single define after the reader
has resolved its name. Checked forms pass the original form to the
evaluation wrapper before it clears the checker context. Scripts and
unchecked loads use the same marker. It is restored on both exits.
A call to eval in a top-level expression gets no marker.

The first probe recovered both versions of same but missed both
frames in a small namespace. Both functions had been inlined and the
inline chains kept only cells. Withholding inline bodies fixed the
probe but the typed suite, which inspects the generated code, ran for
over 90 seconds before being stopped. The normal run took half a second.

Instead, record the procedure installed for each inlined name at native
compilation, only in tracking mode. The usual chains keep their original
size. The typed suite then passed all 194 checks and 14 comparisons with
untyped code. This snapshot covers a redefinition during a call. It is
not a source map for transformations before native compilation.

The trace filter narrows candidates by exact file path when given one.
Checked both module modes, failed nested loads, dynamic eval and live
redefinition with different and identical bodies on macOS arm64.
A collection on every allocation also kept the two files distinct.

## External source maps for saved programs (2026-12-14)

Keep the optional build wrapper outside the runtime and the default
image. Collect the static definition index, keep just the trace fields,
compress them and pair them with the executable by SHA-256. Resolve the
log with the existing filter. The source map stays with the developer.

On macOS arm64, compared with the ordinary local development builder
after loader tracking, the first wrapper used an absolute builder path.
That lengthened the module roots in the open sample by 112 bytes.
Using the same builder path gave byte-identical output with and without
maps. The two-function sample was 1,833,364 bytes open, 1,833,332 sealed
and 446,404 closed. The map took 242 bytes. For depends the open and
closed binaries were 3,496,560 and 769,236 bytes respectively, again
identical to the ordinary builds. Its 1,102 definition rows took 10,660
bytes with the header and compression. No excerpts in these measurements.

## Expression locations in a second compiler (2026-12-14, M3 Max, macOS)

A prototype recorded byte ranges as it read users' Shen files. It carried
them through macro expansion, translation to KLambda, type annotation
and lowering, then matched instruction sites to native return addresses.
An error could underline the failing expression in a source excerpt,
distinguish identical calls in different branches and give locations for
inlined callers after instruction compaction. Generated forms fell back
to the macro call or an enclosing location. The kernel stayed unchanged.

Prebuilding the instrumented functions cut the median empty launch from
27.84 to 3.25 ms over 30 alternating runs. The separate arm64 development
executable took 2,198,992 bytes against 1,830,472 ordinary. Later, the
experimental `make source-release` packed two images with one runtime.
Only a debug launch reconstructed the second image. Most differences were
shifted pointers. Adjusting candidate heap and symbol references in a
scratch copy before matching reduced one delta from 134,682 to 74,141
bytes, including the predictor. The packer verified the reconstructed
bytes. These were checkout experiments, never release targets on main.

The last stripped launchers included type diagnostics, runtime tracking
and the closed runner delta. The x86-64 binaries ran under Rosetta.

| Target | Ordinary bytes | With debug compiler | Growth |
| --- | ---: | ---: | ---: |
| arm64 | 1,812,802 | 1,971,418 | 8.75% |
| x86-64 | 1,813,927 | 1,968,283 | 8.51% |

Maintenance ruled this out. The generator copied compiler functions
from the kernel and port. Its fingerprint manifest covered 541 functions
at the type-error stage and ended at 545, including 86 watched functions
without hooks. All 405 lowerer definitions were covered. Even after the
debug image replaced hooked definitions in place and kept an independent
lowerer only for equivalence tests, each lowerer change meant reviewing
fingerprints. Comparing symbolic instructions, nested code and literal
bits also needed separate occurrence tests. Identical code could still
point at the wrong call.

### Lowering costs across whole loads

We tried a single lowerer with a global switch in 18 functions. With
the switch off, ten passes over already parsed input after two warmups
cost an extra 1.32% of CPU time for the lowerer and 0.74% for the port
over 41 alternating pairs. We then measured whole loads on arm64.

We timed the outermost `shen-jit.lower.toplevel` on entry and exit,
including exceptional exits, with a monotonic clock in a separate
scratch runtime. The interval includes calls into the JIT and collector
during lowering and a small timer cost. The timer returned to depth
zero on each run. Divide its median across seven processes by the
ordinary whole-process median. The kernel, extension, StLib without Tk
and contract jobs use the independent benchmark drivers and checks.
The two module jobs load the descriptor and evaluate 1.

Each workload ran in 41 fresh-process rounds with varying order. The
last two columns are median paired wall-time changes from the unmodified
executable with 95% bootstrap intervals. None of the timed comparison
binaries contains the timer.

| Workload | Whole ms | Lower ms | Share | Global off | Erased at build time |
| --- | ---: | ---: | ---: | ---: | ---: |
| Datalog | 70.21 | 21.83 | 31.1% | +0.96% [+0.19, +2.59] | −0.09% [−0.60, +0.73] |
| Typed loops | 18.30 | 5.13 | 28.0% | +1.72% [+0.86, +2.46] | −0.29% [−0.90, +0.22] |
| Kernel suite | 159.58 | 32.33 | 20.3% | +0.41% [−0.55, +1.22] | +0.08% [−0.61, +1.28] |
| Extension tests | 27.47 | 7.74 | 28.2% | +1.17% [−0.05, +1.89] | −0.06% [−0.75, +0.42] |
| StLib install | 51.52 | 11.28 | 21.9% | +0.08% [−0.46, +0.80] | +0.13% [−0.93, +0.86] |
| Contract examples | 15.08 | 4.55 | 30.1% | +2.09% [+1.04, +3.31] | −0.46% [−1.19, +0.88] |

Scaling the warm 0.74–1.32% lowering changes by those shares predicts
roughly 0.15–0.41% of a load. Several cold loads cost more. The warm
tests skip first compilation of the hooked functions and use different
inputs. The measurements do not isolate the reason. A second contract
sample also found a slowdown (+2.95%, interval +1.48% to +3.34%).

In a second trial the ordinary build removed the hooks and their temporary
bindings before stage 0. All 405 parsed definitions matched. The lowerer
bytecode, image and development executable were byte-identical to the
originals. If expression positions return, keep one lowerer source and
erase its instrumentation at build time for ordinary builds.

## Definition locations without a debug compiler (2026-12-14)

Use the same @ file suffix for live and offline frames. The index
adds a line to that suffix. Keep the saved-entry and apply behavior
from main. The launcher already reports image load failure if it
cannot create the JIT. The loader only marks top-level define forms.

An isolate can compile a caller first. Share the procedure-to-file
table with all workers so its inline sites retain the same origins
in either compilation order. Only the VM reporting an uncaught
error allocates the captured array of file pointers.

## Runtime tracking (2026-12-14, macOS arm64)

The builder redirects the original procedure and exchanges existing
inline and loop jumps with their fallbacks. A call through a previously
saved procedure is traced too. The last untrack restores the compile
stub. A successful image save ends tracking. The closed runner omits the
tracking compiler.

The VM records the length of the handler prefix through which errors
propagate. Both the wrapper and nested apply extend it only if no user
catch intervenes, then restore the previous length. Ordinary exception
capture keeps the same depth comparison. Even slow primitive tests use
patchable inline guards so tracking never rewrites the stored inline body.

With tracing off, 31 alternating pairs on macOS arm64 ran three million
caught errors, checking the message each time. Median CPU time was 40.19 ms
before and 40.22 ms after. The paired median change was +0.08% (95%
bootstrap interval −0.21% to +0.57%). The capture guard used the same
instruction count, with the compare operands and condition reversed.
One million explicit applications of a one-argument increment took
11.28 and 11.36 ms (+0.70%, −0.10% to +1.60%). The nested apply boundary
now checks for a surrounding catch, so a small cost there remains possible.
The ordinary call path does no tracking check.

The explicit apply loop stresses the path used by `fn` templates past
four arguments and by programs that dispatch through `shen-jit.apply`,
including closed programs. A closed `--dispatch` declaration describes
possible targets. It does not turn every call into an apply.

The slow primitive mode now keeps fused inline guards native so tracking
can patch and restore them without mutating the stored inline body.
Differential testing therefore loses the C comparison for those fused
branches. The core CLI test requests the Boolean as a value with a
dynamic body argument in slow mode, exercising the C primitive directly
before and after replacement. It returns true, then false.

Stripped macOS releases in bytes, including the runner delta. Built the
same one-function printing module three ways and ran every result. The
x86-64 executables ran under Rosetta.

| Architecture | Artifact | Before | Tracking | Change |
| --- | --- | ---: | ---: | ---: |
| arm64 | Launcher | 1,807,496 | 1,810,340 | +2,844 |
| arm64 | Open | 1,762,420 | 1,764,252 | +1,832 |
| arm64 | Sealed | 1,762,420 | 1,764,252 | +1,832 |
| arm64 | Closed | 323,864 | 323,848 | −16 |
| x86-64 | Launcher | 1,805,003 | 1,811,966 | +6,963 |
| x86-64 | Open | 1,767,396 | 1,773,316 | +5,920 |
| x86-64 | Sealed | 1,767,396 | 1,773,316 | +5,920 |
| x86-64 | Closed | 312,880 | 312,864 | −16 |

An alternative in `codex/track-port` restored the depth after a caught
error and cleared stale tracking entries on redefinition. Its stripped
arm64 launcher grew by 464 bytes (1,807,496 to 1,807,960 on the same
pre-origin base). Rethrowing from the wrapper lost the failing callee's
frame. Earlier references skipped tracing and every defun installed by
eval-kl had to look up the tracking list and check membership.

With file tracking enabled the private closure captures the installed
procedure as the origin key. It survives collection and an in-flight
untrack or replacement. The wrapper itself stays out of the trace.
Record a new path only after installation succeeds.

### One compile stub (2026-12-16, Apple M3 Max, macOS arm64)

Compared with the build with shared instruction descriptions. The first
track used to allocate a second executable stub and save 32 bytes
of the shared stub before writing a jump over its entry.
Now the shared helper checks the procedure under the compile lock.
The JIT prepares new sites before publishing the body. The redefinition
callback and patching of existing inline guards and self calls stay as
before. This saves 82 lines of core code excluding comments and blanks.

A closure made after its body has compiled takes the native entry
directly. To exercise the stub, fill a vector with a million closures
capturing distinct numbers before calling any of them. In a separate
instrumented build the counter reached a million stub entries during
the first pass. Looking up tracking state for every closure cost 7.2%
on this pass (4.32 to 4.62 ms), including with seven unrelated functions
compiled first. Only definitions without captures can be tracked, so
skip the lookup for closures with captures.

Median elapsed times in ms over 32 alternating pairs after warmup.
The last column gives the median change within pairs.

| Workload | Before | After | Change |
| --- | ---: | ---: | ---: |
| First calls, one million closures | 4.63 | 4.60 | −1.37% |
| Second pass | 2.32 | 2.29 | −1.46% |
| Create and store four million captures | 17.22 | 17.35 | +0.55% |
| Create and invoke four million captures | 26.18 | 26.34 | −0.86% |
| Track and untrack 100 times | 1.49 | 1.38 | −6.49% |

With the seven extra functions the paired changes were −0.41%, +0.32%,
+0.60%, −0.26% and −8.94%. The 95% bootstrap intervals for all four
closure timings include zero in both layouts. The compile stub and
guest SLJIT streams matched after address substitution on the closure
and tracking probes, contract examples, typed tests and raw numeric code.
Native sizes can vary with placement.

### Direct redefinition (2026-12-16, Apple M3 Max, macOS arm64)

Compared with the single compile stub above. The redefinition callback
encoded whether a JIT was attached and whether any procedure was tracked.
Both facts are already available. Calling `jit_redefine` directly removes
the callback and the special cases for the first track and last untrack.
This saves six lines of core code. The root checker now sees the path
from `program_define` to a possible collection in `stop_tracking`. The
incoming procedure has already been promoted into program space.

An identical replacement must stop tracking before the code comparison
but keep the caller's patch linked for a later change. The CLI test
runs the same caller before tracking, under tracking, after an identical
replacement and after a different one. The generated SLJIT streams
matched after address substitution on this test, the closure probe,
contract examples, typed tests and raw numeric code.

Median elapsed times in ms for definitions installed through `eval-kl`,
32 alternating pairs after warmup. The last column gives the median
percentage change within pairs.

| Workload | Before | After | Change |
| --- | ---: | ---: | ---: |
| 6,000 distinct definitions | 6.52 | 6.60 | +0.85% |
| 10,000 identical replacements | 8.89 | 8.89 | −0.50% |
| 3,000 alternating replacements with calls | 7.79 | 7.86 | +0.52% |
| 10,000 identical replacements while tracking another name | 8.70 | 8.74 | 0.00% |
| 700 cycles of tracking and replacing a definition | 8.46 | 8.46 | −0.42% |

With seven extra functions compiled first, the paired changes ranged
from −0.16% to +1.15%. The 95% bootstrap intervals included zero for
every row in both layouts.

### Sharing native patch writes (2026-12-16, Apple M3 Max, macOS arm64)

Compared two changes to the direct redefinition build above. Both share
the executable write, Apple Silicon write protection and cache flush.
The first `write_patch` trial saved three core lines. Sharing `swap_patch`
saved nine but copied the original instruction out and back into a
record that redefinition immediately unlinks.

A temporary harness compiled callers first, then timed `jit_redefine`
on their actual patch sites. It checked the live and saved bytes across
a tracking exchange, restoration and permanent invalidation. It restored
and relinked the sites outside the timed interval. Median ns per call,
including timer overhead, over 18 runs per build in rotating order after
warmup. The x86-64 builds ran under Rosetta.

| Target | Sites | Before | Shared write | Shared swap |
| --- | ---: | ---: | ---: | ---: |
| arm64 inline | 1 | 128 | 125 | 137 |
| arm64 inline | 10 | 1,104 | 1,122 | 1,180 |
| arm64 inline | 100 | 11,418 | 11,148 | 11,921 |
| arm64 inline | 1,000 | 116,102 | 116,956 | 119,703 |
| arm64 self loop | 1 | 128 | 127 | 134 |
| x86-64 inline | 1 | 33 | 32 | 46 |
| x86-64 inline | 10 | 74 | 73 | 189 |
| x86-64 inline | 100 | 523 | 531 | 1,486 |
| x86-64 inline | 1,000 | 5,364 | 5,306 | 14,487 |
| x86-64 self loop | 1 | 32 | 32 | 44 |

Rejected the shared swap. For one inline site on arm64 the paired median
increase was 8.8% (95% bootstrap interval 7.2% to 13.4%). For one self
loop it was 6.9% (4.8% to 9.4%). On Rosetta the cost was larger. For
the shared write, the intervals for permanent invalidation included zero
at all five inline counts including zero, and for the self loop, on both
targets. Both versions emitted the same SLJIT streams as the baseline
after address substitution on five workloads.

The first shared write moved the two copies that save the live bytes
outside the writable interval. With 1,000 compiled callers, tracking and
untracking 200 times took 1.6% longer in a repeat over 60 rounds (paired
median, 95% interval +0.3% to +3.1%). Kept the original order instead.
The inline helper takes a constant `reversible` argument. Only tracking
saves the old instruction. This saves five core lines. The arm64 runtime
and closed runner and the x86-64 JIT object had identical machine code
in their text sections to the baseline. The same 200 cycles took 50.99
and 50.95 ms over 36 rounds (+0.17%, −1.69% to +0.95%). Each run also
compiled a fresh caller while tracking and checked both an old and a
new caller after replacement.

Retiming permanent invalidation on arm64 with the final helper gave
126 and 126 ns for one guard, 114.1 and 113.8 µs for 1,000. The shared
swap again took longer, 133 ns and 116.8 µs respectively. Even identical
probe text sections gave a small difference under Rosetta for one guard
(32.37 and 32.75 ns). The five independent rounds on arm64 put the kernel
suite at 155 ms for both builds.

### Direct native sweep (2026-12-16, Apple M3 Max, macOS arm64)

Compared with the shared patch writer above. The native sweep callback
was set exactly when the JIT was attached. The builder now checks the
JIT pointer and calls its sweep directly while the old space still holds
forwarding pointers. The JIT takes the recursive compile lock around the
same walk as before. This removes three core lines and leaves the collector
free of compile locking.

Median elapsed times in ms over 32 alternating pairs after warmup.
The last column gives the median change within pairs.

| Workload | Before | After | Change |
| --- | ---: | ---: | ---: |
| 120 collections before creating closures | 8.64 | 8.57 | −0.68% |
| 100 collections with 2,000 live compiled closures | 14.47 | 14.44 | −0.38% |
| Collect after dropping the closures | 0.39 | 0.37 | −4.52% |
| 5,000 temporary evaluations calling an open function | 28.49 | 28.65 | +0.34% |
| 100 builder collections while a worker calls 1,200 fresh definitions | 15.09 | 15.17 | +0.26% |

All five 95% bootstrap intervals included zero. The first four rows ran
in sequence. Every run checked each surviving closure and ended with
9,289 native bodies compiled and 9,014 freed. The worker test also kept a
temporary closure live across the collections. In separate runs dropping
the 2,000 closures freed exactly 2,000 additional bodies in both builds.
With profiling or perf maps enabled, both retained all native bodies.
Six SLJIT streams including
a forwarding and redefinition test matched after address substitution.

## Type-error positions without the lowerer (2026-12-14, M3 Max, macOS arm64)

Use the separate study image to opt into longer type errors. The file,
line, byte column, half-open byte range and supported explanation travel
in the `simple-error` string. The existing launcher prints it. A trap in
that image sees the extension too, so use the ordinary image for code
that compares exact messages. This keeps both the ordinary behavior and
the runtime independent of the tools. The tests compare both messages.
A direct study load can show cleanup frames.

From a checkout with the kernel and bootstrap installed, run

```sh
make -j4 test-type-study
SHEN_JIT_IMAGE=build/study.img build/shen-jit eval -m example.shenmod
SHEN_JIT_IMAGE=build/study.img build/shen-jit eval -e '(study.load "example.shen")'
```

The study version of the module loader routes tc+ files through the
position-aware reader before any expansion. The ordinary loader still
handles tc− sources, dependency order, sealing and module state. Scope
the file, line table, reader records and checking mode to the load and
restore them on either exit. Keep the ordinary around-typecheck callback.
Only the study image changes. The kernel and all 405 lowerer definitions
are unchanged.

The tests selected the written occurrence in 27 failures through both
file and module loading, including
repeated calls, UTF-8 strings, rules, guards, patterns, macro expansions
and forward declarations. The 24 single-form checks also compared the
underlying checker outcomes, inference and gensym deltas. Only present
an explanation when the evidence agrees. A custom datatype can give
the same literal several types.

All 31 copies and the module loader entry have digest checks. Four
copies read tokens and forms, seven process applications and macros,
ten follow proofs, six handle declarations, checking and evaluation.
These first 27 lost locations in a namespace. Four additional kernel
functions carry them through qualification. The namespace regression
now identifies the literal in who.bad at bytes [64,70). In all there
are 24 kernel copies and seven from the port. The suite also exercises
nested mixed modules and typed loops with optimization on and off.

The proof edges use the expression operand with binders numbered in
definition order. Hash the printed normalized body and arity to avoid
the list hash budget of 256 nodes. The four handwritten byte reader
functions also check local names because their hooks match those names.
Renumbering generated checker variables passed. Changing a proof operation
failed. The tests inject changed signatures into the reader, port checker
and module loader and require an error naming each one. On a kernel or
port update, review the reported functions, operand roles and proof edges
before updating `proof.shen`.

### Where the study image grew

The first build installed the 27 copies with eval-kl and loaded the Shen
helpers as source. Saving after each group gave these incremental sizes.
Shared symbols are charged to the first group using them.

| Addition | Bytes |
| --- | ---: |
| Resave without tools | 96 |
| Reader and location helpers | 26,468 |
| Proof and explanation helpers | 66,908 |
| Four byte reader copies | 2,452 |
| Processing and macro copies | 3,976 |
| Checked loader and declaration copies | 880 |
| Ten proof copies | 33,608 |
| Port checking copies | 1,912 |
| Signature reference, empty tables and context, net | 216 |
| Total | 136,516 |

No file records exist at save time. Most growth came from loading the
helpers as user definitions, including the material kept for inspection.
Compiling them with the copies at stage 0 instead brought the module
image to 1,442,684 bytes. Namespace support brought it to 1,446,588,
60,304 bytes above ordinary (+4.35%). This includes 356 bytes for the
final resave and globals. The change saves 76,212 bytes overall.
Repeating the checker benchmark below on the module image gave 60.44 ms
ordinary, 61.21 ms for its ordinary checker and 62.97 ms for its proof
checker (+4.26% paired against the ordinary image).

The original standalone image grew from 1,386,284 to 1,522,800 bytes (+136,516, 9.85%).
These are image sizes alone. In 41 alternating runs, 20,000 checks of
a previously read numeric definition with an equality test and two
branches took 59.76 ms median CPU time in the ordinary image, 59.72 ms
using the ordinary checker in the study image and 62.02 ms with proof
tracking. Paired median changes were −0.43% (95% bootstrap interval
−0.96% to +0.54%) and +4.35% (+3.59% to +5.09%). This isolates checking
and excludes reading, indexing and reporting.

### Checkout support after adding loader origins

The guards caught both changed port definitions. The unchecked module
route now records file origins when requested. The checked loop passes
the original form to the evaluator for the same purpose. A regression
test checks that a successfully loaded typed function still reports its
file on a later runtime failure.

With runtime tracking the ordinary image takes 1,389,880 bytes and the
separate study image 1,450,096 bytes (+60,216 or 4.33% on macOS arm64).
The study file is a complete second image. Building and testing it leaves the ordinary
image and executable byte-identical. The checkout target runs in the
dynamic Linux x86-64 Shen/Scheme bootstrap job using its external kernel.
Keep the experiment paired with the matching checkout until a release
format is chosen.

For the cost of disabled lowerer hooks, see “Expression locations in a
second compiler” above.

### Places from the checker's goal hook, without copies (2026-12-14, M3 Max, macOS arm64)

Asked whether an extension over a small kernel hook could replace the 31
copies, as namespaces and programmable pattern matching hook in. With
`*spy*` on, `shen.system-S` and `shen.system-S-h` already announce every
goal to `shen.show`. Kernel functions are sealed here. Unsealing
`shen.show` and redefining it was accepted, but the compiled checker kept
calling the old one. So branch `type-hook` overrides `shen.show` in the
port (11 lines, standing in for the kernel hook): with a function in
`shen-jit.*goal-hook*`, it passes the goal, assumptions, bindings and
continuation to it and goes on. Without one it prints as before.

`tools/type-hook/locate.shen` (368 lines) records the goals during a
load. When a definition fails, it checks each recorded goal again alone,
with fresh Prolog variables, and places those that fail:

- A pair is a subterm, by identity, of the largest recorded goal whose
  shape matches one subterm of the failing rule. The source is shaped as
  the checker sees it: the kernel's macros applied node by node, its
  `shen.process-application`, and currying as `shen.curry` does, with
  generated lambda variables compared by position. What a macro takes from
  its call keeps its place. Parts are searched in checking order: patterns,
  guard, action.
- An atom has no identity. A goal that is the last premise of its parent
  receives the parent's continuation, which places it as the parent's last
  element. Otherwise it needs a unique shape in the rule.
- The smallest place wins. A curried fragment reports its application.
  Goals asking a function symbol alone against an arrow type are dropped:
  the checker's second application rule asks this of every symbol with a
  signature, and it fails in good code too.

Positions came from the study's reader. The port's own reader recording
them would do the same.

All 27 study cases came out at the study's place, after three changes
made while tuning on them: `shen.process-application`, part order for a
guard written as the body, and dropping operator goals.
`tools/type-hook/heldout.py` then compared 18 failures not used for tuning
with the study's own output. Sixteen matched. The other two were more
precise than the study. For `(map (/. X (+ X 1)) L)` against
`(list string)`, the study gives the `/.` expansion and the hook gives
`(+ X 1)`. For `(let A 1 B "two" (+ A B))`, the study gives the whole
`let`, which a macro nests, and the hook gives the `B` in `(+ A B)`.

Recording during a load that succeeds cost nothing measurable. Over 11
alternating runs, the median for `buffer` with its requirements went from
15.89 to 16.06 ms (+1.1%, 1,736 goals), and for the typed loops from 11.00
to 10.95 ms (−0.5%, 1,456 goals). Analysis runs only after a failure.

The explanations followed, as the study gives them, from the culprit's
goal alone. The expected type is the goal's. A literal names its kind, a
fresh term the type its assumption gives it, `type` its annotation, and an
application or a partial one, as a lambda, its function's declared result.
The argument line names a written call whose signature asks for exactly
that type. As in the study, they appear only for ground, familiar types, in
a guard, an action or a top-level form, and without user datatype rules.
A failed load takes back the signatures it declared, so the locator keeps
the signature list it saw while checking. With these, 43 of the 45 messages
matched the study's exactly, place, explanation and argument line. The other
two are the places above where the hook is more precise. There it adds
"Expected string, but + is declared to return number." and "Expected number,
but B is bound to string." with "Argument 2 of + requires number.", where
the study gives no explanation. With the explanations the locator is 481
lines.

Namespaces and modules came next. Inside a namespace the checker sees
qualified names: `who.bad` for `bad`, `who.g` for `g`, and nested
namespaces qualify twice. The locator finds the definition by its written
name inside any namespace form and reads the prefix off the checker's name.
It compares shapes with each symbol cut to what follows its last dot, and
qualifies a written call before `shen.process-application` when only the
qualified name has an arity, as the kernel does. Explanations look up the
one signature whose last part is the written name. A module needs only an
entry point. The goal hook records whatever its loader checks, and the file
is the one `shen-jit.module.*checking-file*` holds when the failing goal
is recorded. Five namespaced failures were added: one definition, a call to
a namespaced function, an argument to one, a function from another namespace
through `use`, and nested namespaces. All 50 failures were then loaded as a
file and as a typed module. 96 of the 100 messages matched the study's
exactly. The other four are the two failures above, in both modes. (After
the library fixes below, the `cases` failure joined them: 94.) What the
locator cannot place, such as a failure under user datatype rules, now
keeps the checker's own message rather than raising an error of its own.
The locator now runs in the ordinary image. It loads the study's reader
and position tables from `build/study-extra.kl`, without the checker
copies. It is 581 lines: 100 for namespaces, modules and the fallback.

Then library code. `tools/type-hook/plant.py` plants errors in the typed
sources of 12 library modules: `json`, `frame`, `io`, `regex`, `smt`,
`hyperloglog`, `http`, `cursor`, `buffer`, `deadline`, `clock` and
`words`. It replaces one token after a definition's signature: a number
with `"x"`, a string or a boolean with 0, or a variable's later occurrence
with `"x"`. It loads the module in each image and takes the planted token as
the answer. The first sample, 23 errors, showed four faults:

- `set` in `words`, which shadows it, was taken for the special form. The
  locator now asks the kernel's own namespace handler to expand the
  namespace again. That rebuilds the forms, so the written and qualified
  forms are walked side by side: positions from one, names from the other.
  This replaced the cut at the last dot and the guesses about prefixes, and
  is the kernel's rule exactly.
- A failed module load takes its datatype rules out of scope, and any load
  its signatures. So goals over a struct or a function of the same file
  failed when checked again. They are checked again under the rules and
  signatures the checker had.
- An atom inside a macro's expansion, as in `(/. E 0)`, `(error "...")` or
  the last form of a `do`, got the expansion's place. An atom that occurs
  once among the call's parts and once in the expansion now keeps its own.
  This also gives `"two"` in the `cases` failure above its own place.
- One mutation replaced a variable where `let` binds it. Mutations now take
  only a variable's later occurrences.

With these, on the sample tuned on (seed 1, 61 errors), the hook placed 59
exactly on the planted token. The study placed none exactly. Every one of
its places contains the token but is a whole expression, mostly a macro's
expansion, from 9 to 1,453 bytes. The other two are `(= "x" 65535)`, which
the hook places at `65535`: `=` takes its type from its first argument, so
that is where the checker fails. On a fresh sample (seed 2, 83 errors) the
hook placed 82 exactly. The last was a literal inside a list literal,
`[9 10 "x"]`, which it places at the list. Each load takes about 0.1 s in
either image. The locator is now 589 lines: the namespace handler replaced the
name cutting, and the rest added about 40.

Explanations need ground, familiar types. The study also leaves them out
whenever user datatype rules are in scope, and every library module has
some: each struct brings its own. So no library failure was explained.
The locator now explains under user rules too. The culprit's goal fails
under them, so its expected type, the literal's kind, the variable's
assumption and the declared result still hold. It now names in the
argument line only a call written in the source, which keeps
`shen.proc-nl` from an `error` expansion out. With these, 11 of the 61
were explained, for example "Expected boolean, found a numeric literal.
Argument 2 of frame.reader.busy-> requires boolean." The rest involve
types such as `fixnum` or a struct, which the explanations leave out. The
27 study cases, all placed again, and the 50 compared (94 of 100 messages
as the study's, the other six more precise) show no change from this, as
they have no user rules.

Left as they are: the locator uses kernel internals by name
(`shen.system-S-h`, `shen.insert-prolog-variables`,
`shen.process-application`, `shen.lookupsig`, `shen.special?`,
`shen.freshterm?`, `shen.deref`, `shen.*sigf*`, the namespace handler and
`shen.x.namespaces.directive?`) and restates `shen.curry`'s six rules, but
copies no definition. Expanding a namespace again repeats its publishing,
with the same values. Spying also makes
`shen.signal-def` print a line per definition. A kernel hook consulted
beside `*spy*` but independent of it avoids that. That is a few lines in
`t-star.shen`.

### Places from the kernel's type failure hook and source positions (2026-12-15, M3 Max, macOS arm64)

Two kernel changes, in [Shen-Language/shen-sources#121](https://github.com/Shen-Language/shen-sources/pull/121), replace what the
locator took from the port and the study. `shen.*type-failure-hook*`, set
to a function, gives it each goal `system-S-h` tries while a failed rule or
expression is checked a second time, as `[shen.goal X A Hyps K]`, then the
failure. The extension `shen.x.source-positions` reads source as the
kernel's reader does, with a tree parallel to the forms that gives the input
remaining at each list's and atom's start and end. The kernel's reader does
not change.

The locator now records the hook's events instead of overriding
`shen.show` and spying, and reads positions through a copy of the
extension, `tools/type-hook/source-positions.shen`. Kernel 43.8 released
both; once Shen/JIT moved to it, the port's `shen.show` override and
`shen-jit.*goal-hook*` were dropped, and the port is again as on `main`. One walk in source order turns positions into offsets, comparing
list cells by identity, and fills the same tables as before. The study's
reader, 37 KB in the image, and the dependency on the study's build are
gone; setup takes 1.2 ms where it took about 10. Spying no longer slows the
parts of a load that pass, or prints a line per definition. The study and
the locator's test scripts both run on `build/shen-jit`.

On a Shen/JIT build of that kernel the results are those of the spying
locator, or better: `test.py` 27 of 27, `heldout.py --all` 92 of 100 messages
as the study's, `plant.py` seed 1 59 exact and seed 2 (8 per file) 83 of 83
exact. The two messages fewer than the 94 above are `[X "y" X]`, in a file
and a module, which the locator now places at `"y"` rather than the list, as
the extension positions atoms inside the `cons` forms of a list literal;
that also places seed 2's `[9 10 "x"]`. A failing `smt` module loads in
29.8 ms; located after the failure, which loads it again, in 52.9 ms, where
spying took 86.7; with the locator loaded beforehand, in 42.6 ms. A module
that passes takes 5.8 ms more with the locator loaded, its own load and
setup. The locator is 622 lines.

### Type error locations by default (2026-12-15, M3 Max, macOS arm64)

The locator became `lib/type-errors.shen` (586 lines), and Shen/JIT places a type error from a
checked file by default. The owner chose the default over a module loaded on request, and the
kernel's source-positions extension goes in the image as the other kernel extensions do, from
its KLambda, so the copy in `tools/type-hook/` is gone.

- `shen.*type-failure-hook*` is set only around the kernel's `shen.typecheck` of a form that `load`
  or the REPL read (`shen-jit.module.watched`, through a fourth argument of `shen-jit.typecheck`),
  and only when nothing else set it. Set for the whole image, or for a whole load as a first
  version had it, it would also double the cost of every failing `typecheck` that code asks only
  to test a type, as `refine` around the check and `input+` do, and keep what such a check tried.
- Every function of the locator covers every input: 34 of them end with a clause that raises a
  plain error, which the handler around the locator turns into no place. Falling off a function's
  clauses makes the kernel ask whether to track it, reading the answer from standard input. A node
  with no place, an atom written at the top level, as in `1 : string`, which the reader records by
  the list cell that holds it, is never picked: it was, and made `type-errors.explain` fall off.
- The recorder keeps the last failure only, with the signatures, datatypes and file it had. The
  message stays the kernel's. Placing happens where an uncaught error is shown, the REPL's
  `shen.toplevel-display-exception` and, through `shen-jit.module.report-uncaught`, `main.c`, so a
  program that catches the error sees what it saw before. Only the message the kept failure would
  raise is placed, and only once.
- The library loads after the failure, so nothing about it costs a load that passes, and the file
  is never loaded a second time, which would run its top-level forms again; it is only read.

Against `main` at edbd9001 (kernel 43.8), medians of 11 alternating runs, before the hook was
narrowed to each check: a `smt` module with an
error planted in `smt-proof.shen`'s `check-step` fails in 38.6 ms, where it took 31.2 ms without a
place; `regex`, which passes, loads in 58.1 ms against 57.3. The executable grows from 1,834,568
to 1,843,076 bytes, 5.4 KB of it the extension. `make test-type-errors` has the study's 27 failures
at the study's places and 23 held-out ones as the locator placed them, in 30 ms.
Run through the plain executable, the comparisons with the study (`heldout.py --all` and
`plant.py`, above) give what they gave with the locator loaded by hand: 92 of 100 messages as the
study's, seed 1 59 exact and 2 elsewhere, seed 2 83 of 83. The two scripts and `tools/type-hook/`
then went: the test holds what they checked that does not need the study.

The type study is gone too, never released: `tools/type-study/`, `make test-type-study` and its
step in CI's Shen/Scheme host job. It copied 31 functions of the kernel's checker, reader and loader and
of the port, which had to be reviewed by digest at each kernel move, as at 43.8, and built an image
of its own; the locator needs neither. `tests/type-errors.shen` keeps its 27 failures, at the places
it gave.

### Type error locations at the REPL (2026-12-15)

What the REPL reads is placed too: the port keeps the text of each input, which the kernel's reader
leaves in `shen.*it*`, and the locator reads that instead of a file. The place is the culprit's
text, with the list around an atom when that is at most 60 bytes on one line, since a line and a
column add little to one input. `evaluating` hides the input while a form evaluates, as it hides
the file, so that a check the evaluation makes is not placed in it. It puts the input back when the
evaluation returns, without a handler: `shen-jit.finally` raises an error again without its frames.

### Backtraces through cleanup handlers (2026-12-15)

An error raised by a form a checked file evaluates printed the frames of the handlers that cleaned
up after it, `shen-jit.failed`, `shen-jit.finally` and `load`, and never the function that raised
it: a handler that catches an error records no trace, and raising it again records the trace of
the handler. The kernel's `shen.check-eval-and-print` did the same with its own `trap-error`, which
takes back the types a load declared. Running `shen-jit.finally`'s handler through
`shen-jit.apply`, whose nested call passes the error on, did not help: the frame walk stops where a
nested call returns into C, short of `eval-kl`, so nothing was recorded at all. Two primitives now
do what the tracing wrapper does for its own handler, in the same frame: `shen-jit.trace-through`
lets the handler pushed next pass a trace through when nothing outside would catch the error, and
`shen-jit.trace-restore` puts that back. The trace of the first raise is kept, as only the first one
an evaluation records is. The port's `shen.check-eval-and-print` cleans up through
`shen-jit.on-error`. A type error that the port recorded is the checker's, and shows no trace, from
the REPL or the launcher (`shen-jit.module.type-failure?`).

## Launching saved entries (2026-12-17, Apple M3 Max, macOS arm64)

The executable trailer protects a saved program from launcher options and
image overrides before loading. The loaded entry names what to call. Kept
these decisions separate. Look up the optional entry slot without interning
a name. Also tried using the existing saved_entry bit from option parsing
through invocation and error handling. Kept both changes. The main VM owns
the program even when source evaluation is unavailable in its closed image.

Median milliseconds over 60 rotating launches, comparing the original
interning lookup, a slot lookup alone and the shared launch decision.
HTTP used 18 rotations.

| Work | Original | Slot | Shared decision |
|---|---:|---:|---:|
| Evaluate (+ 1 2) | 4.92 | 4.99 | 4.90 |
| Same with stlib | 5.64 | 5.60 | 5.57 |
| Saved application | 4.39 | 4.44 | 4.37 |
| Closed application | 2.10 | 2.17 | 2.13 |
| Load HTTP response | 90.11 | 90.13 | 90.55 |

Peak heap agreed. Startup images differed only by build ID. Without
interning the unused entry name, a saved image with one extra definition
had different symbol positions but the same size and reloaded result.
With collection at every allocation and an absent image override, the
application evaluated source and its closed counterpart skipped that arm.
Both received --stage1 as data. The stripped runner gave the same closed
result. The closed suite also checks workers, callbacks and traces.

## C11 declarations in configured source analysis (2026-12-17, M3 Max, macOS arm64)

The C grammar treated a header's `_Static_assert` as a call in each of the three reference
units. The full runtime scan had 17 unowned calls and lost a unit to `_Thread_local`.
The configured parser now blanks assertions and the storage specifier in its own copy,
preserving offsets. The compiler still sees both. The new profile counts each kind of
edit, and the graph reader still accepts the previous profile.

The reference check now requires zero unowned calls and rejects assertion calls even
inside functions. All 14 units parsed on macOS, covering 154 compiler symbols. With GCC 14
on Linux arm64 the three reference units passed, and the full scan reported four exclusions
in system headers (NEON intrinsics and signed typedefs).
