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

We tried a single lowerer with a global test at each hook. With the
switch off, lowering took 20–31% of six whole workloads. Across 41
rounds the median whole-load cost was +0.96% for Datalog, +1.72% for
typed loops and +2.09% for the contract examples (+2.95% in a repeat).
The kernel suite, extensions and StLib install ranged from +0.08% to
+1.17%, with intervals spanning zero.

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

The ordinary image now takes 1,388,208 bytes and the separate study image
1,448,408 bytes (+60,200 or 4.34% on macOS arm64). The study file is
a complete second image. Building and testing it leaves the ordinary
image and executable byte-identical. The checkout target runs in the
dynamic Linux x86-64 Shen/Scheme bootstrap job using its external kernel.
Keep the experiment paired with the matching checkout until a release
format is chosen.

### Disabled hooks in the lowerer

In a separate scratch build, put a global test in the generated KLambda
of 18 lowerer functions before stage 0. Use the existing false spy
global as a stand-in for the switch. Bind a result once, then test the
global before dispatching a hook for normalization, rewrites, marks,
emission or the final instruction. Save the pre-emission instruction
count where the hook needs it. The experiment measures only the off path.

Lower each already parsed file ten times after two warmups. Across 41
alternating pairs the lowerer itself took 64.15 ms of CPU time without
hooks and 64.90 ms with disabled hooks. For the port the medians were
23.08 and 23.28 ms. Paired changes were +1.32% (95% bootstrap interval
+0.94% to +2.05%) and +0.74% (+0.29% to +1.24%). A global guard at
each site costs time. Keep expression tracking separate for now.
A build-time choice that erases the checks in the ordinary lowerer
would avoid that cost without maintaining a second lowerer.

### What lowering costs in a whole load (2026-12-14, macOS arm64)

Timed the outermost `shen-jit.lower.toplevel` on entry and exit,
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

The build-time experiment used the same hooked KLambda input. Before
stage 0, replace each guarded hook with the original result expression
and remove the temporary instruction-count bindings. The result matched
all 405 parsed definitions. The lowerer bytecode, full image and complete
development executable compared byte for byte equal to ordinary. The
last column thus measures timing noise. Prefer build-time removal in a
single source if expression mapping resumes. No hooks or transformation
pass were added to the ordinary build.
