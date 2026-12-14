# Tree-sitter bindings

`lib/tree-sitter.shen` parses source code using existing Tree-sitter grammars. It returns owned,
immutable snapshots with tree traversal, byte/point ranges, syntax-error information and structural
query captures. Native parsers, trees, cursors and queries are closed before returning to Shen.

This complements [grammars written in Shen](grammar.md): Tree-sitter supplies existing source-language
grammars, while the Shen library handles application formats and binary protocols.

## Build and load

Install Tree-sitter's development package, version 0.25 or later, then build the optional adapter:

```sh
make tree-sitter
build/shen-jit eval -m tree-sitter -l program.shen
```

`pkg-config` finds an installed runtime. Alternatively, set `TREE_SITTER_CFLAGS` and `TREE_SITTER_LIBS`,
or `TREE_SITTER_SOURCE` to an unpacked runtime source root. A source build embeds that runtime in the
optional adapter; Shen/JIT itself has no Tree-sitter dependency. `CC` and `CFLAGS` are supported.

For the C examples in a checkout or source tarball, the following builds the adapter with
the pinned runtime and compiles the C grammar separately. It prints both paths and reuses
the libraries when the inputs are unchanged.

```sh
make deps-tree-sitter
sh tools/tree-sitter-c.sh build
```

Use `./build/tree-sitter-c.so` as the grammar path (`.dll` on Windows). See the
[source-facts example](../example-apps/source-facts/README.md#extract-a-directory) for a
complete command. Run `make test-tree-sitter` to check the bindings and applications.

The fetch script verifies SHA-256 and retains upstream licenses with the sources in `.deps/`.
It pins runtime 0.26.13 and C grammar 0.24.2. Ordinary builds never fetch or build them. Static Linux
tests run pure validation and skip native work before dependency checks, compilers or Python start.

Binary archives include the adapter source and build script. From the installation root:

```sh
sh lib/build-tree-sitter.sh lib/shen-tree-sitter.so
# MSYS2 UCRT64: sh lib/build-tree-sitter.sh lib/shen-tree-sitter.dll
```

`sh tools/tree-sitter-deps.sh .deps` fetches the same pinned dependencies in a binary installation;
set `TREE_SITTER_SOURCE=.deps/tree-sitter` when building against that runtime.

Use `.dll` for the grammar on Windows too. Grammars may require their own external scanner sources
or C++ compiler; follow that grammar's build instructions. Distribute the chosen runtime/grammars
and their licenses with applications. Grammars are native executable code.

Loading the facade never invokes a compiler. It searches `./build/`, `./lib/` and the current
directory for `shen-tree-sitter.so` and `.dll`, then the same from the executable's directory. Set `treesitter.*adapter-files*` before loading to
use another location. The adapter ABI is 1. Fully static executables cannot load native bindings.

## Languages and parsing

`(treesitter.load-language Name Files Entry)` returns `(:result.ok Language)` or `(:result.err Error)`. Name is a
display string, Files is a nonempty list of shared-library paths to try, and Entry is the grammar's
zero-argument C entry name. Missing libraries/symbols, null languages and incompatible grammar ABIs
are structured errors. Load a language once and reuse it across files.

```shen
(define example.language
  Files -> (treesitter.load-language "C" Files "tree_sitter_c"))

(define example.parse
  Language ->
    (treesitter.parse Language (buffer.from-string "int main(void) { return 0; }")
      [[input-limit 1048576] [node-limit 100000] [timeout 2000]]))
```

`treesitter.language-name` and `treesitter.language-version` give the name and accepted grammar ABI.
The language retains a reloadable FFI entry, with the grammar library kept loaded by the FFI. It
does not retain a native pointer in a saved image. A restored image needs compatible libraries at
its configured paths; every operation resolves its entry again and checks ABI compatibility.

`(treesitter.parse Language Input Options)` returns `(:result.ok Snapshot)` or `(:result.err Error)`. Input is a
[byte view](buffers.md), including subviews and views over sized foreign memory. Parsing is UTF-8;
NUL and malformed text are length-counted input, and can produce syntax-error nodes. No text decoding
or newline normalization happens before parsing. Syntax errors return trees, not parse failures.

The adapter copies the selected source range to stable native storage before parsing,
then returns a managed source snapshot. Changing or closing the original input afterwards cannot
change it. Foreign input must stay open while its initial copy is made. Parsing never borrows a
managed address that a collection could move.

## Snapshot traversal

Node IDs are one-based within a snapshot. Root is 1; absent parent/child/sibling is 0. IDs enumerate
all visible nodes in preorder, including punctuation, comments, missing tokens and `ERROR` nodes.
Keep each ID with its snapshot; a numeric ID alone cannot identify its owner.

| Function | Result |
| --- | --- |
| `treesitter.root Snapshot` | Root ID |
| `treesitter.node-count Snapshot` | Total node count |
| `treesitter.parent Snapshot ID` | Parent, or 0 |
| `treesitter.first-child Snapshot ID` | First child, or 0 |
| `treesitter.next-sibling Snapshot ID` | Next sibling, or 0 |
| `treesitter.children Snapshot ID` | Child IDs in source order |
| `treesitter.child-by-field Snapshot ID Name` | First child with that field, or 0 |
| `treesitter.kind Snapshot ID` | Grammar node kind, such as `"identifier"` |
| `treesitter.field Snapshot ID` | Field linking this node to its parent; `""` when absent |
| `treesitter.named?`, `missing?`, `node-error?`, `has-error?`, `extra?` | Flags, each taking Snapshot and ID |
| `treesitter.start-byte`, `end-byte` | Half-open byte range |
| `treesitter.start-point`, `end-point` | `[Row Column]`, both zero-based; columns count bytes |
| `treesitter.text Snapshot ID` | Copied source string for the range |
| `treesitter.source Snapshot` | Fresh byte-view copy of the complete source |
| `treesitter.fold F Initial Snapshot` | Apply `F Accumulator ID` once per node in preorder |

Accessors reject IDs outside the snapshot. The source getter copies so it cannot mutate the retained
source. Snapshots contain only managed bytes, strings and vectors; they survive images and GC, have
no native close operation, and can be shared for reading. Their internal representation is private.

Each node uses 48 record bytes plus shared kind/field tables and its share of source storage. Captures
use 16 bytes each plus names. Shen accessors read those records without a foreign call per node.
Creating a snapshot still copies the whole tree; this is a batch API, without incremental editing.

## Structural queries

`(treesitter.query Language Input Query Options)` parses once, runs the structural query, and returns
the same snapshot with captures attached. It does not reparse an already exported snapshot. Each
capture refers to a node in that snapshot, so text and parent traversal use the matching source.

```shen
(define example.definitions
  Language Input ->
    (treesitter.query Language Input "(function_definition) @definition"
      [[capture-limit 1000] [match-limit 1000] [timeout 2000]]))

(define example.first-capture
  Snapshot ->
    (let Node (treesitter.capture-node Snapshot 1)
      [(treesitter.capture-name Snapshot 1) (treesitter.kind Snapshot Node)
       (treesitter.start-point Snapshot Node)]))
```

| Function | Result |
| --- | --- |
| `treesitter.capture-count Snapshot` | Number of captures |
| `treesitter.match-count Snapshot` | Number of matches, including matches without captures |
| `treesitter.capture-node Snapshot CaptureID` | Node ID |
| `treesitter.capture-name Snapshot CaptureID` | Capture name without `@` |
| `treesitter.capture-match Snapshot CaptureID` | One-based match sequence |
| `treesitter.capture-pattern Snapshot CaptureID` | Zero-based query pattern index |

Capture IDs are one-based and returned in match order, preserving multiple captures per match and
repeated captures of a node. They are not a globally sorted stream of byte positions.

The [C query engine](https://tree-sitter.github.io/tree-sitter/using-parsers/queries/3-predicates-and-directives.html)
does not evaluate predicates/directives. This binding rejects every predicate/directive, including
`#eq?`, `#match?` and `#set!`, rather than silently ignoring them. Filter capture text in Shen. Queries
with no captures are permitted. Query syntax errors retain their upstream category and byte offset.

## Bounds and errors

Options are `[name number]` pairs. Unknown, repeated, negative, fractional or out-of-range values raise
before native work. Source/query quota failures, native failures and timeouts return structured errors;
no partial tree or truncated capture set is returned as success.

| Option | Default | Maximum |
| --- | --- | --- |
| `input-limit` | 8388608 | 268435456 source bytes |
| `node-limit` | 262144 | 4194304 nodes; minimum 1 |
| `capture-limit` | 65536 | 1048576 captures; zero permitted |
| `match-limit` | 65536 | 1048576 matches; minimum 1 |
| `result-limit` | 67108864 | 536870912 payload bytes |
| `timeout` | 30000 | 2147483647 monotonic milliseconds; zero expires immediately |
| `query-limit` | 1048576 | 16777216 query bytes |

The result budget counts retained source, node/capture records and UTF-8 name bytes. It excludes
managed object overhead and the upstream parser's temporary allocations. The node limit is checked
after parsing, before exporting records. A query also has a fixed 65536 active-match-state limit;
exceeding it fails rather than losing matches silently. These are result/input bounds, not a hard
limit on all native parser memory. Upstream Tree-sitter's default allocator aborts on allocation
failure; the binding does not replace its process-global allocator.

A language loaded in one isolate can parse in any other: it holds the name of its foreign entry, which
every isolate calls, and each parse makes its own parser. Load languages before spawning, as loading
defines a foreign function, which only the builder does.

One native operation owns each parser/cursor. Parse/query progress callbacks check the monotonic
deadline during the native work; flattening checks it too. Query compilation and native destruction
have no upstream progress callback, so the deadline cannot preempt those calls. There is no separate
cross-thread cancellation API yet. The budget covers native analysis; Shen input normalization and
managed result conversion/collection are outside its timed phase.

Use `treesitter.error?` to recognize an error value and a labelled pattern such as
`(:treesitter.error operation <- Op ...)` to match it. Error accessors are `treesitter.error-operation`,
`error-domain`, `error-code`, `error-offset`, `error-resource` and `error-message`. Domains are `foreign`, `native`, `language`, `query`, `predicate`,
`limit` and `timeout`. Query error codes are upstream `TSQueryError` categories; offsets are bytes in
the query, starting at zero. A language error's code records its rejected ABI when available.

## Index Shen definitions

From a checkout, build the optional adapter and the vendored Shen grammar.
`make source-index` uses the runtime from `make deps-tree-sitter` if present,
or the installed development package. It needs a build that can load libraries.
The generated parser is included, so the Tree-sitter CLI is optional.

```sh
make source-index
build/shen-jit script tools/source-index.shenmod lib/net/ipv6-headers.shen tools/guide.shen > build/definitions.jsonl
```

The indexer writes one JSON object per explicit `define`, `defmacro`,
`defcc`, `defprolog` or `datatype`, in file and source order. It never
evaluates the input. Each row has the file path, kind, name as written,
enclosing package and namespace names in `scope` from outermost to innermost,
and the signature text or `null`. Repeated definitions have separate rows.

For each definition and each entry in its `rules` array, `line` and `column`
start at one and count lines and bytes. The zero-based byte range
`[start, end)` slices the original file. Only functions and macros have
individual rule ranges. This jq command lists the rules of `header`.

```sh
jq 'select(.name == "header") | .rules' build/definitions.jsonl
```

The `qualified` field gives the name after resolving package or namespace
prefixes, imports, aliases, shadows and literal externals. An unknown
name is `null`. The indexer collects interfaces across blocks before
matching names, so files can refer to definitions supplied later.
It follows renamed exports and re-exports. Computed externals are left
unknown. The indexer never runs the expressions that would compute them.

### Find definitions, references and callers

Pass a `.shenmod` file to include its sources and transitive dependencies.
The indexer reads the descriptors without loading the program. These
commands follow the indexer's own use of `ts.parse` to `treesitter.parse`.

```sh
build/shen-jit script tools/source-index.shenmod --definition treesitter.parse tools/source-index.shenmod
build/shen-jit script tools/source-index.shenmod --references treesitter.parse tools/source-index.shenmod
build/shen-jit script tools/source-index.shenmod --callers treesitter.parse tools/source-index.shenmod
build/shen-jit script tools/source-index.shenmod --xref tools/source-index.shenmod > build/references.jsonl
```

Use a qualified name or a published alias. `--definition` returns every
matching definition. `--xref` emits all reference sites and `--references`
selects one name. `--callers` reports the first direct call in each
calling definition. A function passed by `fn` or `function` appears as
a reference of kind `function` and does not count as a direct call.

Each reference has a `caller`, the name as `written`, the resolved
`qualified` name, a `kind`, the location of the name and a list of
`candidates` with definition locations. The `status` describes the match.

| Status | Meaning |
| --- | --- |
| `candidate` | One visible written function definition |
| `ambiguous` | Several definitions, all retained |
| `system` | System name with no indexed definition |
| `unresolved` | No visible definition, as for some generated helpers |
| `unknown` | Qualification depends on computed externals or an unavailable or conflicting export |
| `dynamic` | A variable in function position |

Descriptor inputs have a `module` name. Dependencies come from explicitly
supplied descriptors first, then the [module path](modules.md). A module
sees its own definitions and those of its requirements. Unrelated roots
cannot supply candidates. Loose files have `module` set to `null` and
share a separate search space using the indexer's system names, including
those from `numbers`.

The search covers expressions and guards in written `define` rules. It
skips patterns, signatures and protected data. It does not expand macros,
run custom syntax handlers, follow dynamic module loads or pick the
definition installed at a particular time. Treat matches as navigation
hints. A clean syntax tree does not imply valid Shen.

A source file over 16 MiB, a read or parse failure, or a tree containing
syntax errors stops the command with a nonzero status.

See [Annotate a backtrace](cli.md#annotate-a-backtrace) to match frames to definitions.

## Source facts application

[The source-fact extractor](../example-apps/source-facts/README.md) walks C headers/sources through
the filesystem library, reads one bounded file at a time through our own I/O, and emits NDJSON for
files, function definitions and direct calls, with enclosing-definition identity and conservative
linkage hints. Output uses bounded buffering and safe filesystem
replacement. This is a starting fact source for Datalog or repository tooling; it does not resolve
C names, preprocessing, indirect calls or dependencies semantically.
[Source facts in Datalog](../example-apps/source-deps/README.md) consumes that export and adds
explicit call matching, diagnostics, reachability and reverse impact queries.
An optional compilation-database mode runs bounded compiler preprocessing through our subprocess
library and records configuration, preprocessed coordinates and file-scope function declarations.
