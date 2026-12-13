# Change maps and the history server

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Change maps (2026-12-01, Apple M3 Max)

`make change-map` (`tools/change-map.shen`, with `tools/change-map.sh`) prints, for the working tree against `main`
or `BASE`, the definitions changed in each module, the modules, example apps and tools that load those modules, and
the test targets that load any of them, with how many of those `test-libs` and `test-core` run. Definitions come from
`read-from-string-unprocessed`, which expands no macros, so nothing is loaded: a top-level form whose head is
`datatype` or starts with `def`, qualified by its namespace, compared as a form, so comments and layout are no change.
The module graph is the descriptors' `requires`. What a target loads is read from what `make -n` prints for it and,
in turn, from the scripts it names and the Shen files given to `-l` or `load`: `-m` arguments, Python's `"-m"`
lists, `module.use` calls, descriptors named by their path, what a descriptor a script writes out requires, and a
script's `$here`. All 152 sources of `lib/`,
`example-apps/` and `tools/` read; it takes about 5 s, nearly all in `make -n` over 54 targets.

Checked against AGENTS.md's table of what to run, module by module: of 60 rows (each library and example app it
names), the map names every target the table does in 58. The other two are `net/udp` and `net/tcp`, for which the
table says to run both suites; each suite loads only its own, through `tests/net_udp.shenmod` and
`tests/net_tcp.shenmod`, and code they share maps to both. For a library others load, the table says `test-libs`:
the map finds 22 of its 23 targets for `buffer`, and 2 for `socket`. It also names suites the table leaves out,
the stress and sanitizer targets among them, which load the same modules.

- **Not seen:** a module named through a variable (`-m "$dir"`, a Python variable), which it counts without
  following: 26 of the 54 targets have one, most in shared scripts whose callers name the descriptor; calls a macro builds; Prolog and Datalog rule bodies; and what
  a datatype rule changes without a call. Files in `lib/` that no module lists, such as the C adapters, and files
  outside `lib/`, `example-apps/` and `tools/`, are listed as not mapped.
- **Rejected: following every file a target's scripts name.** Shen test files name fixtures and other tests, so
  `test-kernel` reached `tests/typed.shen` and `test-overrides` reached `buffer`. Only scripts, `-l` and `load` are
  followed.

The same day: a changed file that no module lists maps to the test targets whose texts name it, or a directory
above it, by a path with a `/`. A script's own directory is written out where a variable set from `dirname` of `$0`
names it, which is how `lib/build-curl.sh` names `curl.c`. Paths under `build/`, `src/` and `vendor/` are left out:
`make -n` prints the build's commands only while it is out of date, so they would come and go. A path's `./` and
`DIR/..` are taken out, and a directory just below the top, such as `tests`, which `test-fs` named, maps nothing.
Over the last 100 commits on `main` without merges, read against today's tree: 130 of the 133 changes to `tests/`
map (16 as sources of test descriptors, 114 named), and 56 of the 59 commits that touched `tests/` map whole, where
before none did; the three left are `native_fuzz.py`, which only `fuzz-native` runs, a Shen file a Python script
names as `here / 'bignum_oracle.shen'`, and `test_runtime.c`, which only its build rule names. Of `lib/`, 80 of 81,
`process-win.h`, which `process.c` includes by its bare name, being the one left; `src/` maps nothing (87), as
planned, and what else is left is `generated.sha256` (18), the `Makefile` (12), CI's workflows, `site/` and
`VERSION`. 35 of the 209 changes to documentation map too, to the suites that read the pages, such as `test-curl`,
which runs `docs/curl.md`'s examples. The table's check is unchanged. Run on `f859583e`, which changes `layout` and
`refine` and five tests, it names `test-smt` for the tests and 14 targets in all, 10 of them in `test-libs`.

A `declare` counts as a definition of the name it types, and another top-level form gathers with those of its head,
shown as `(export ...)`. A target whose `make -n` fails, as without `make deps`, is named in a warning, as its loads
are then missing.

A commit or a branch maps too, with `HEAD=REV`: the script checks `REV` out in a temporary directory with `git
worktree`, links `.deps`, runs there with itself from the current tree, and removes the checkout, also when it stops on
an error. Either way the change runs from where `HEAD`, or the working tree, leaves `BASE`'s history, their merge
base, so a branch is read without what `main` gained since, and the output says so when that is not `BASE` itself.
`BASE=f859583e~1 HEAD=f859583e` gives what a checkout made by hand gave; a run takes about 7 s.

Then turned round, as the map is for seeing what a change did and how it connects, not which
suites to run: it reports each definition a change adds, removes or changes, with what it calls and the data it
touches before and after (a property written with `put` and read with `get` or by its qualified name, a global with
`set` and `value`), what calls it, and the links between areas the change makes or breaks; the suites take its last
line. Names are qualified as `shen.x.namespace` qualifies them (externals, imports, `use` prefixes, system
functions, through `shen.sysfunc?`), and shown without the definition's own namespace. A call resolves only into an
area its own can reach: its module, what that loads, and `src/`. On `f859583e` it says that `layout.size` now calls
a new `layout.sized`, which writes the property `layout.size` that the new `refine.layout-size` reads: a link from
`refine` to `layout` that no call shows, as `refine` does not require `layout`. On `b04cf73e` it shows the lowerer's
`float-from`, `word-from` and four more removed and their callers calling `load-register` and `root-of` instead.
Removing `json.scan-fail` in a scratch edit gave `STILL CALLED BY` and its seven callers. A file added or removed
whole gives its definitions by kind and, if new, its entry points, which nothing in the sources calls: the commit
that brought `bignum`, 441 lines at one a definition, became 16. Ten recent commits mapped without an error; about
7 s each, nearly all `make -n`.

- **Rejected: a link for each pair of areas.** `refine` already reached `layout` at the base, through the property
  `layout.made`, so the new property did not show; a link through data is kept for each property or global.
- **Rejected: resolving a call by name in every file.** The lowerer's `took?` came out calling `lib/`'s `float`,
  which it never loads.
- **Rejected: callers through resolved calls alone.** A removed definition's callers no longer resolve, so none
  showed; the index also keeps each qualified head as written.

A page, the same day: `make change-map HTML=FILE` writes the report as JSON into `tools/change-map.html`, which draws
it in three columns: callers on the left, the definitions the change adds, changes or removes in the middle,
grouped by area, and what they call and the properties and globals they touch on the right, with edges for calls
the change adds (green), removes (dashed red) or keeps (grey), and new links between areas at the top. Pointing at
a definition leaves only what it connects to. A definition with more than 8 callers gets one node that counts them
by area; a file added whole is one node, whose edges are its new links. The text report now comes from the same
data, and is the same, line for line, on five commits. Looked at in the app's browser pane: on `f859583e` the
property `layout.size` sits between `layout.sized`, which writes it, and `refine.layout-size`, which reads it; on
`b04cf73e`, pointing at `load-register` shows the six definitions that now call it. Pages of 21 to 33 KB, no
script errors.

- **Rejected: an edge from each side of a call between two changed definitions.** Both definitions' entries report
  it, one as a new call and one as a caller, which drew it twice; the page keeps the one that says what changed.

How a definition is called, the same day: a define's arity, the patterns its first clause has before `->` or `<-`,
and its type, the `{ ... }` after its name or its `declare`, are compared across the change, and each call's number
of arguments is kept, so a changed arity comes with the callers that give another number. Partial application
allows those, so they are shown, not judged; the page draws them in red. Giving `json.scan-fail` a third parameter
in a scratch edit named its six callers that pass two; `read`, which passes it along, is not one of them. Over the
71 of the last 100 commits on `main` that change Shen code: 24 arities changed in 12 commits, every caller updated
with them, so none was named; 5 types in 1, `d126a04a`'s TCP listener hashing over `buffer.storage` where it had
`buffer.view`; a link between areas made or broken in 13; no errors. Running the map on its own source showed three
definitions it no longer called, which went.

Two fixes from looking at pages: a new module's links were drawn from its first new file, so `140ce315` showed
`refine -> smt` coming from `refine.shen` where `refine-prove.shen` makes it; each link now names the file of the
definition that makes it. And a file of rules alone, as `refine-facts.shen` is, read "no definitions": a file added
or removed whole now also counts its other forms by head, `39 (refine.trust ...)`, past a namespace's header.

What changed inside a definition, the same day: a define's or defmacro's clauses, each its patterns up to `->` or `<-`,
its body and its guard after `where`, are compared in order, a clause pairing first with one of the same patterns,
then with the one in its place; forms that gather under one head are compared the same way. The report says
`clauses 2 -> 4: 2 added` or `clause 7's patterns, body and guard changed`, and the page shows the clauses before
and after on a click. Over the 71 of the last 100 commits on `main` that change Shen code, 66 of the 256 defines
that changed said nothing but who calls them; now none does, with 257 lines on clauses and 17 on groups of forms,
and no errors.

- **Rejected: pairing clauses by position alone.** A clause added before a changed one paired the new clause with
  the old one and called the changed one added; pairing by patterns first gives "1 added; clause 3's body changed".

C, the same day, where a change touches it and `make deps-tree-sitter` has run: `check-roots.shen` gains `facts`,
which writes each function's name, whether it is static, its parameters' count, its signature, its calls with
their arguments' count and, for a changed file, its tokens past comments and its text, from the same Tree-sitter
reading and the same resolution, a static callee written with its file and a call through the C API's table as the
function in `ffi.c` behind it. The change map reads those as records: each C file an area, linking as `check-roots`
says, a function changed where its tokens do, shown by lines. Over the 24 of the last 100 commits on `main` that
change C, which it read before as nothing: all read, no errors, 197 functions added, removed or changed, 9 arities
and 12 signatures changed, among them `restore_raw` gaining `bool in_prog` and `clear_raw` losing its `VM *`, and 12
links between files, as `closed.c` came calling into `objects.c`, `program.c`, `heap.c` and `ffi.c`. On
`68d357f9`, `set_string`'s lines show the root fix as committed. A run that reads C takes about 11 s on an M3 Max,
4 of them building the adapter and grammar.

- **Rejected: building the facts as strings.** Prepending a piece at a time is quadratic in a function's source, and
  two files ran past five minutes; written to the stream a piece at a time, they take a tenth of a second.

Primitives, the same day: `sj_primitive` and `emit_prim` hold every primitive as an arm of a `switch`, so a change to
one read as `line 200 changed` in a function of 350 or 800 lines. The facts now give each function's arms, each run
of case labels `P_...` sharing statements, with its tokens and calls, and pair `enum Prim`'s labels with
`primitive_table`'s names, whose order `prims.c` says matches. A changed arm names its primitive and the Shen that
calls it; a changed helper names the primitives whose arms call it. Over the 6 of the last 24 commits changing C that
touch those switches: 41 primitives named and 9 helpers, no errors. `7ee44d66`, the fresh vector's known length,
reads as `absvector`, `<-address`, `address->`, `shen-jit.struct-ref` and `shen-jit.filled-vector` changed in
`emit_prim`, `<-address` called by 154 definitions in 16 areas; `153a49fc`'s one line in `sj_primitive` as
`shen-jit.sealing`, called by `shen-jit.module.unsealed-unless-loaded`. A primitive only generated code calls, as
the Prolog ones the lowerer emits, shows no Shen caller: the map reads source, not what the lowerer makes.

A summary, read first, the same day, in the text and at the head of the page: each area's definitions changed, added
and removed, past declares, with other forms and whole files; then what to look at first: every definition removed
but still called, every changed arity, and at most 8 changed types, 8 links made or broken and the 5 most called
primitives whose C changed, each kind with a count of the rest. On the page each item goes to its definition. A
change with none of those says so: `68d357f9`, the root fix, does. Over 8 commits of each kind, no errors; the
busiest, `2a035269`, now opens with `emit_memory_base`'s new parameter and `=`, called by 1,198 Shen definitions,
where it had listed 25 items before the counts were capped.

Speed, the same day: a map took 7.7 s on `f859583e`, a change to Shen, and 11.0 s on `68d357f9`, a change to C,
three runs each on an M3 Max. About 7 s of each went to the test suites, `make -n` for each of 54 targets and what
that reaches, and 2.3 s of the second to building the Tree-sitter adapter and C grammar. The suites, a check on the
testing table rather than what a change did, are now gathered only with `SUITES=1`, and `tools/tree-sitter-c.sh`
builds the adapter and grammar into `build/tree-sitter-c`, again only when their sources, compiler or flags change,
for `check-roots` too. The same two maps now take 0.63 s and 1.1 s, the same reports but for the suites' line, and
7.5 s and 8.1 s with `SUITES=1`, line for line what they gave before. `make check-roots` takes 0.3 s once built.

Bindings, the same day: the libraries' Shen reaches their adapters' C by name, as `(define-foreign-procedure c-stat
adapter "shen_fs_stat" 2)`, and the map read both sides without joining them, so a changed adapter function showed no
caller. A binding now calls the C function it names where the C read defines it, which leaves out libc's and the
like; a C function shows the bindings that reach it, naming it or a function of its file that calls it, with the
Shen that calls those; and `define-foreign`'s types give its C a number of arguments, which the arity check uses.
A binding that gives another number, or that named C here and now names none, comes first in the summary, and C is
read where a change touches Shen with `define-foreign` too. The 11 `define-foreign` bindings to this repository's C
agree with it. Over the last 100 commits on `main` and the 14 that change adapter C, 111 in all: no errors, 11
reports changed, and only by what the bindings add: 19 lines on the Shen behind a C function, as `curl.c`'s
`initialize` reached by `curl.version` and `curl.open`, 7 links from a library to its C, and in the commits that add
a library, its exported functions gone from the entry points nothing calls. Planted in a copy, a binding given one
argument too many, a binding renamed and a C function renamed each come first. What still shows no caller is C
reached only through a pointer, as `qsort`'s comparators, curl's callbacks, `pthread_once`'s function and the
runtime's handler tables, and a static function in a header, as `file.h`'s `sj_fopen`, whose callers in other files
name it without its path.

C callers, the same day: over those 111 commits, 27 lines said a C function had no caller, for 24 functions, and
every one was wrong. Ten were static functions in a header, as `file.h`'s `sj_fopen` and `value.h`'s `obj_words`,
named with the header's path while the files that include it call them by name; thirteen were named as a value
inside a function, a handler given to `call_c`, a callback to `qsort`, `pthread_once` or `atexit`, a signal
handler stored in `sa_sigaction`; and one, `win_library_open`, was called through `#define library_open
win_library_open`. `check-roots.facts` now writes a function's references, each function it names other than as a
call's function, past its parameters, locals and itself; gives a call through a macro defined as a function's name
to that function too; and names the files each file includes with quotes. The map counts a reference as a call,
names a header's static functions as any other's, and lets a file outside the runtime reach what it includes and
what includes it, as `lib/process.c` its two platform headers. Over the same commits, no errors and no line says
no caller found; 24 reports changed, by calls gained, 17 new links, most into `include/shen.h`'s inline functions,
and 3 gone with the files `6df35002` removed. A map that reads C takes 1.2 s, from 1.1 s.

C data, the same day: 40 of the last 100 commits that change C add or remove a `vm->` field in their changed lines,
and the map showed none of it. `check-roots.facts` now writes, for each function, the fields of the VM it reaches
as `vm->FIELD` and the variables declared outside functions it names, past its own declarations, each a write
(an assignment to it or to a field or element of it, `++`, `--`, or taking its address) or a read; a variable a
`.c` file declares static is written with its path. The map takes them as data, as Shen's properties and globals
are: on `68d357f9`, the root fix, `set_string` now "no longer writes field vm->args", the slot it kept its string in
while interning, and calls `vm_root` and `vm_unroot` instead. Links through data from one area are now one line,
and of the rest, those to one area: a field most functions use made a link from every file to every other, and
`6df35002` had 121 of them; `68d357f9`'s four files reading `vm->args` from `main.c` are one line. Only `vm` is read
as the VM, the runtime's name for it, so `ticking->check_limit` and `c->vm->x` are not seen, and a removed function
shows only who still calls it. Over the 111 commits: no errors, 12 reports changed, by reads and writes added, as
`jit_call_nested` reading `vm->c_stack_limit`, which `vm_note_thread_stack` writes, in `6df35002`; 113 s for all,
from 110 s. Deduplicating a function's accesses with `adjoin` made the facts take minutes, as the JIT's emitters
name thousands; a dict keeps them at 0.3 s for the runtime.

A call of `put`, `unput`, `get`, `set` or `value` was read only as the property or global it touches, never as a
call, so the primitives `set` and `value` showed no Shen caller: `5e6f3ca5` said so of both. They are calls too
now, which resolve to no definition, so a report names only the data, as before, and the primitives name their
callers: 12 and 10 there, 11 and 9 in `e0fca523` and `bceff917`, all in the lowerer, as the libraries had no
descriptors yet. Over the 111 commits, no report changed.

The port's KLambda and the tests' Shen, the same day: of the last 100 commits on `main`, 7 change
`src/port/shen-jit.kl` and 48 change a test's Shen file outside a test module, and the map read neither, nor named
them: `13257742` changes 11 lines of the port and adds three test files, and showed only `registers.shen`. The
port's 188 defuns are now definitions, always read, as `src/`'s Shen is: a defun has its parameters' arity and its
body's calls, past top-level strings, KLambda's comments, and a changed one shows its cond's clauses, or that its
body changed. A changed test file outside modules is read as its directory's area, which may call any module, as
the script that runs it chooses. A type in braces after a definition's name was read as mentions, so a define named
as a type, as numbers' `fixnum`, counted as called by every typed definition, and so did a defstruct's field
types: 18 lines over the 111 commits said a definition called `fixnum`, and now 2 do: `float-poly-of`, which does,
and the link from `refine.expand-type`, which passes the symbol as a type, as the map cannot tell data from a
function passed. Over the 111 commits: no errors, 113 s as before; 60 reports changed, 54 now
with a tests area, from 9, and 9 with `src/port`; primitive changes with no Shen caller went from 23 to 12, as the
port's defuns call them.

Top-level forms, the same day: a form outside definitions, as a test's check, a `(set ...)` or a `(load ...)`,
was read only for whether it changed. 105 of the 267 test files are mostly such checks, and 64 top-level `set`s in
10 files of `lib`, `src` and `tools` write globals. The forms of a file with one head are now one group, shown as
`(struct-test.check ...) in tests/structs.shen`, with the calls and data of all of them, which defines nothing but
calls, writes and reads as a definition does: a changed group shows what it now calls, a definition shows the
checks that call it, where the commit reads their file, and a global the top level that sets it. A test file
outside modules may reach any module, test modules too, as `tests/typed.shen`'s checks call `tests/typed/mutual`;
so a call now resolves to its own area's definition where it has one, which took out three links to another test
module's `check`, `dot` and `now`. Over the 111 commits: no errors, 114 s; 46 reports changed, 197 lines name a
group, 30 say a global is written by a top-level `set`; names listed as entry points nothing calls went from 235 to
144, and "no caller found" from 21 to 17, as checks call them. `13257742`'s `loops?` is now "called by (let ...) in
tests/buffer_registers.shen".

A test, the same day: `tests/change-map.sh` builds a small repository in a temporary directory, with one of each
thing the map reads, maps its change from the working tree and again as a commit, checks the page's JSON for the
fields it draws, and compares the report with `tests/change-map.expected`, in about a second; `make
test-change-map`, and in `test-tree-sitter`. It skips without git, on a static build and on Windows. Writing it
found three faults outside real checkouts, which have every file it looked for: C files were listed with `$(ls
...; find lib ...)`, and with no `include/shen.h` the shell's `set -e` ended the substitution before `find`, so
adapter C read as removed; the Makefile was read for aggregate targets with suites off; and `find` over missing
directories wrote to standard error. A header's static functions were named without their path twice, in the facts
and in the map, so breaking either changed nothing; the map's copy is gone. Of eleven faults planted in a copy of
the tools, ten fail the test: header statics, signatures as calls, the port's KLambda unread, bindings, a binding's
arity, references, the VM's fields, top-level forms, the C listing and `get` as a call. A `defun`'s parameters read
as calls changes no report, as they are variables.

Primitives, the same day: the 17 lines over the 111 commits that still said "no Shen caller found" were all on
primitives. 10 were removed ones, named by their label, as `P_THREAD` in `6df35002`, since only the head's table
was read and a removed primitive is not in it. The other 7 were primitives that Shen names only as data, as
`shen-jit.reserve-pvars` and `gc-pvars` in `56718fe6`, which the lowerer emits from `[prim Op ...]` templates,
and `shen-jit.s32` in `2a035269`, which the lowerer lists, the port registers and `numbers.shen` lists among its
ops. A removed primitive now takes its name from the base's table. One that the head's table no longer names and
no Shen defines is gone, and goes first under what to look at where Shen still calls it or names it; none of the
10 is. The base's facts read `ops.h` and `prims.c` every time, as enum and table pair only together, which costs
about 30 ms. Shen that mentions a primitive's name without calling it is "named as data by", apart from its
callers: `s32` is named by five of the lowerer's definitions, the port's `register-primitives` and `numbers`. Over
the 111 commits, "no Shen caller found" with nothing after it went from 17 lines to none, and 55 lines in 7
reports name Shen that names a primitive.

Three faults came out of this. A changed file with no definitions on either side, as a header of types alone,
read as new: `win32.h`, changed in `1b275a4a`, and `worker.h`, deleted in `6df35002`, showed as "(new):
nothing". A file's status is now git's. The facts were parsed once for the functions, again for the primitives
and again for the includes, and reading the base's primitives made that costly: 3.77 s against 3.53 s on
`0c5258d3`, which changes `jit.c` alone. Each file is now read once, and that commit takes 2.44 s; the 111
commits take 104 s, from 114 s, and `f859583e` and `68d357f9` are as before, 0.68 s and 1.22 s. Reading the
table's files also keeps the globals they declare known at the base, so `image_load` and `write_copy` in
`4cc33ce0` no longer "now read" `primitive_count`, which they read before too. A global declared in another
unchanged file still reads as new to a changed function that already read it, as the base reads only the
changed files.

Names at the base, the same day: the facts know a global, and a function named other than in a call, only where a
file they read declares it, and the base read only the changed files. A changed function that read a global of a
file the change leaves alone, or passed one of its functions, before and after, so "now read" or "now called" it,
and the map drew a new link between the two files. A fixture case shows all of it: `heap_grow` reads `heap_floor`
and passes `limits_reset`, both of `limits.c`, on both sides. A file in the facts' list may now be read only for
the names it declares, writing nothing, and the base reads every file the head does that way, but the changed
ones; that replaces reading `ffi.c`, `ops.h` and `prims.c`. Over the 111 commits no report changed: `primitive_count`
was the only such global, and reading `prims.c` already gave it. It costs about 0.06 s where a commit changes
several files, as `68d357f9`, 1.25 s to 1.31 s, and nothing measured on `0c5258d3` or `4cc33ce0`; the 111 commits
take 104 s, as before.

What a test may call, the same day: the last 17 lines over the 111 commits that said "no caller found" were on
library definitions that a test calls, as `curl.get-to`, called in `bfe26c93` by `tests/curl_stream.shen`, which
that commit adds. A test outside modules could reach every module, but those libraries had no descriptor yet, so
`lib/curl.shen` was the area `lib`, which no test reached. A test outside modules now reaches every area of Shen.
Over the 111 commits: 2 lines left, `show-server` in `6df35002` and `check-roots.main` in `b8f6831d`, which a
shell script calls; 7 reports changed, by `tests -> lib` links made, and in `6df35002` two gone, as removing
threads took `tests/bench`'s `datalog.parallel.collect-db` and `source_deps_batch.shen`'s `batch-execute`; 104 s.
- **Rejected: reading every test file, changed or not.** It added test callers to 28 reports, fixed none of the 17
  beyond the reach, and cost 0.05 to 0.18 s a commit, a quarter of a small one's 0.7 s.

Calls moved, the same day: a definition whose part moved into a new one listed every call that went with it as
one it no longer makes: in `2e31ce29`, `unboxed` "no longer calls" 19 functions that the new `unboxed-loop` calls,
under the new `unboxed-ahead` it calls. Such calls are now apart, as "now through unboxed-ahead: code-form, ...":
those a changed definition no longer makes but reaches through definitions it now calls that the change adds, and
the added ones those call, each under the first. Only those added count: through an existing definition, a call
dropped could hide behind one made far down. Over the 111 commits: 28 reports changed, 61 lines show 152 calls
moved, and of the 204 "no longer calls" lines 35 are gone; in `4cc33ce0`, `image_load` now reaches `is_header`,
`obj_words` and `restore_raw` through `restore_objects`, and still no longer calls `rebase_symbols` and three
more; 105 s.

What to look at first, the same day: every changed arity went first, though over the 111
commits none of the 52 had a caller giving another number of arguments, and none was exported: each changed with
its callers, as the lowerer's `hoisted-branch` in `2e31ce29`. In 11 reports they were all there was to look at. An
arity change goes first now only where a caller gives another number; otherwise it stays in its definition's
details, and the page marks it plainly, not in red. Types stay first: the map cannot check a caller against a
type. Over the 111 commits: no arity item first, 62 reports with nothing to look at first, from 51; 111 s.

Four small gaps, the same day. A defstruct had no facts, so the function its `(printer F)` names had no caller:
`show-server` in `6df35002`, one of the last two "no caller found", and now "called by server". The C facts took
only `vm` as the VM, so `e->vm->F`, `l->vm->F` and `c->vm->F`, 15 of about 1,015 field accesses in
`src/runtime`, were no data; a field named `vm` is the VM too now, which gives reads and writes of `vm->program`,
`vm->stress` and `vm->args` and moves two data links. A file that defines one name many times, as the refine
tests do, listed it as often among its entry points ("refused" 14 times); each is listed once. And bytes that
begin no UTF-8 sequence, as `c#255;` in a test's string, went into the page's JSON raw, which a strict reader
refuses; they are U+FFFD there now, as a browser showed them, in 4 of the 111 pages, and the text keeps them.
Over the 111 commits: 10 reports changed, every page is UTF-8, "no caller found" is down to `check-roots.main`,
which a shell script calls; 107 s, and 68d357f9 1.26 s as before.

The first version of the JSON fix wrote a character of several bytes with `drop`, which here takes a string,
and so failed on the first one; the fixture's page did not get written, and the test ended without a word, as a
failing command under `set -e` ends it: a failed page now says so, with the error. The fixture also showed a new
untracked file of a changed area listed after the others in the working tree and in path order in a commit, as
git's diff gives them: the changed files are sorted by path now, as git sorts them.

A review by another agent, the same day, found faults that none of the 111 commits happens to show. The first
three and the page's areas have fixture cases that the tools before failed; a failed read was checked by planting
an error in the facts, the relative paths by running the test with them, and the escapes and includes by hand:
- **The base's reach came from the head's descriptors.** A module that stops requiring another and calling it
  showed neither "no longer calls" nor the link gone, as the base's call no longer resolved. Each side now has
  its own reach, kept in its index, the base's from its own descriptors: those the change leaves alone, and the
  base's copies of those it changes or deletes.
- **A primitive's label was compared in its first arm only.** `arithmetic` in `prims.c` has two switches with
  `P_ADD`, for fixnums and then floats, so an edit to the second went unseen; every arm counts now.
- **A declare's and a datatype's types were calls**, where a type shares a define's name, as `hue` in the
  fixture. A declare calls nothing now, and a datatype only what its side conditions call, which the
  typechecker runs: ignoring datatypes whole lost `numbers.t`'s `if (shen-jit.fixnum? X)` in `2a035269`.
- **C that failed to read read as C with nothing in it**, "jit.c: no definition changed", as the script left an
  empty file of facts; it removes the file now, and the report says which C it does not read.
- **The page took the area of a callee from its name**, so a static C function, `src/runtime/heap.c#helper`,
  went under `src/runtime/heap`; a call carries its definition's area now.
- **Relative TREE_SITTER_SOURCE and TREE_SITTER_C_SOURCE** broke both scripts, which read in another
  directory; they are made absolute first.
- Smaller: INT and TERM now end the scripts by exit, so that dash, CI's `sh`, runs their EXIT traps, which
  remove a revision's temporary worktree (macOS's `sh` already did); the test's probe for a static build now
  skips only on that build's own error, as `tests/tree_sitter.sh` does; the facts write the `#` of a `c#`
  in C text as `c#35;`, so that `c#10;` in a comment is not read back as a newline; and an include's `../` is
  resolved. Paths with spaces are left: no tracked path has one, and the script splits its lists on blanks
  throughout.
Over the 111 commits no report changed, every page is UTF-8; 110 s.

The reviewer's second pass found the base's records still took their area from the head's descriptors, so a
module the change deletes was its directory at the base, which the base's reach did not connect: `19ea7869`
deletes `tools/c-nodes`, and showed one link gone, `tools -> src/port`, where five went, to `tree-sitter`,
`src/port`, `buffer`, `result` and `io/file`. A base record takes the base's area now, a file read again where
its module changed, and a deleted file shows under it. A callee on the page takes the area of the definition its
call resolves to, where two areas define the name. A fixture case deletes a module that another calls; over the
111 commits only `19ea7869` changed; 110 s.

Types first, the same day, as arity went: every changed type went under what to look at
first, 25 over the 111 commits in 10 reports, and in 21 every caller changed with it. One goes first now only
where a caller is one the change leaves alone, which the map cannot check against the new type, naming those
callers; a caller in a file the change adds counts as changed. 4 are left, all in `d126a04a`, the `hash-*`
definitions that `tuple-hash` and `seed-port` call; 64 reports have nothing to look at first, from 62; 109 s.

The page, looked at, the same day: checks through a stand-in DOM had read its data, not how it reads. In a
browser, `2a035269`, which changes the arms of 25 primitives in `emit_prim`, showed "40 callers of =", where
the summary says 1260: a primitive keeps 40 callers for the page, and the node counted those, as written when
the namers were added; it takes the counts now. Its left column held a group for each primitive, and a lowerer
definition naming several showed only the last, each note writing over the one before. A function with one
such primitive keeps a node with its count and areas, with several one for its callers and one for its namers,
the most used first ("Shen calling 22 of its primitives: = (1260), cons? (222), ..."), and up to 8 definitions
show one by one with every primitive each calls or names. A changed node lists 6 primitives and counts the rest,
`emit_prim` 25 before, and shows the calls moved into a new definition, which only the details had: `unboxed`
in `2e31ce29` gave no reason for its gone calls. `68d357f9` and `d126a04a` read as they should. All 111 pages
run their script without error.

The fixture's page, looked at the same day, holds what no commit of the 111 does, and read as it should but for
three things: a caller that a changed type leaves alone was marked only in the summary, where one giving a changed
arity another number is red on the graph too; the summary's type item was black among the red ones it now
belongs with; and a primitive had "1 Shen callers". The report carries the names of what is changing, which the
summary and the page share; such a caller is red now, on its node and edge, and the definition says who.

What code may do, the same day: a diff of lines and calls says what a definition does differently, not what it can
now do. The map now spreads five effects over each side's calls: collect, from `vm_collect`, as `check-roots` finds
it, over the same 206 functions of `src/runtime`, `include` and `lib` (counting a C function's real calls only, not
the callbacks it names, which made 9 more); call error, from Shen's `error` and `simple-error` and C's
`sj_raise_value`, though not what a primitive raises in C, which near every definition may; do I/O, through the
kernel's streams and files; write state, a global or a property; and call C, through a binding. A changed
definition shows what it now may do, with its way there, and no longer may; an added one, what it may; and a
definition the change leaves alone whose effects change shows under the changed one first on its way, as "shapes.say
now may do I/O, and so may 1 definition this change leaves alone: user.said", on the page after what to look at
first, and on the node of such a caller. A definition the change removes or adds is not one whose effects change,
which at first blamed `6df35002`'s `sj_primitive` for the functions removed with threads. Over the 111 commits: 53
reports changed; changed definitions gained 19 effects and lost 19, and 28 definitions the change leaves alone
changed through 11 causes, as `git.bytes<` no longer calling error, and with it six of `git`'s, where `buffer.u8`
gave way to a primitive, and `layout.writer-def` now writing state through `layout.made`, and with it five; 248
added definitions say what they may do; 0.05 s more a commit, 113 s for all.
- **Rejected: effects to catch the moving-GC bugs.** Probe 1 tested "newly reaches `vm_collect`" on the archive
  commits that brought them, and it found none: two came in new functions, and in the others the collector
  changed, not what the victim reached. Over the 111 commits one changed function newly may collect, and none
  left alone does. The effects stay for what they say about a change, not as a check.

What kind of change, 2026-12-02: the summary counted what changed in each area, which says how much, not what
sort. Each area now has a line for each kind of change it has, from what the map already finds, naming the
definitions: interface, what code the change leaves alone sees (an arity or a type changed where a caller is
left alone or none is found, a binding, exports, a datatype or a declare, a definition removed but still called);
new (entry points, which nothing but tests calls or the change exports, helpers, and new files); gone; effects;
behaviour (definitions that call or touch something else, apart from calls moved, then those that keep their
calls, data and effects, then other forms); and refactor (calls moved into new definitions, and an arity or a
type changed along with all its callers). `2e31ce29` reads "refactor: unboxed's calls moved into
unboxed-ahead; arity of hoisted-branch 7 -> 8, hoisted-in 5 -> 6 and hoisted-check 5 -> 6, with their callers
changed too", beside the three definitions that call something else and the one that only changed inside. Over
the 111 commits, 100 reports have such lines: behaviour 219 lines in 90 reports, new 163 in 71, refactor 49 in
35, gone 42 in 21, effects 18 in 16 and interface 12 in 11; the rest of each report is unchanged, and so is the
time, 110 s. The fixture gained a definition removed that nothing calls, an arity changed with its caller, a
datatype changed and a struct added, so that each kind's phrases show.

What the lowerer makes, the same day: a change to the lowerer showed as Shen definitions changed, which says
how the lowerer reads, not what code it makes. Where a change touches `src/lowerer`, `src/port` or a program
lowered as a test, the map now runs `make generated` at each side, the base from `git archive` and the head
from the working tree or the commit's checkout, both with this checkout's host and kernel, so that only the
change differs, and compares the stage 0 files function by function: those lowered otherwise from the same
KLambda (each side's `.forms`), grouped by the instructions they have more or fewer of and their frame slots,
with the sums, and those whose KLambda changed, came or went. Making both sides takes 1.1 s, 0.55 s each and
0.1 s for the archive: proposed as the largest option, to be asked for as `SUITES=1` is, it is cheap enough to
run whenever the change touches those files. Over the 111 commits, 21 touch them, and all 21 compared: 14 make
the same code for every function whose KLambda stayed, as `b04cf73e` ("unify register-loading helpers") and
`bba8e374` do, so that, as far as this corpus goes, they read as refactors; `56718fe6` (Prolog) lowers 10 kernel
functions otherwise, with 38 fewer `capture`s and 38 more `prim`s; `f219b198` 7 of the port's, with 8 more
labels among them; and four others from one function to four. The rest of each report is unchanged, and the run
took 147 s, from 110 s, 1.8 s more on each of the 21. The corpus has no typed code, whose lowering
(`registers.shen`) 12 of the 18 commits that change the lowerer change, so a typed change reads as the same
code for the corpus, as `2e31ce29`'s three fixes do, with one function of the lowerer lowered otherwise as it inlines one
they change; lowering typed programs at each side would need each side's built image, and is left out. A
fixture case stands a `generated` target in that copies what the fixture holds, for each kind of group.

Parts, the same day: the page led with the call graph, which says where a change reaches, not what it does. It
now leads with parts: the definitions a change adds, removes or changes, joined where one calls another in a new
way, titled by the one whose calls reach most of the others, each with its code at both sides. The owner found
that too heavy on diffs, for a page meant to replace them, so each part says in sentences what it now does
otherwise: when each call happens, under which tests, guards and handlers, matched across the sides by what they
test; the clauses, values, data and effects it gains or loses; a binding or a caller giving another number of
arguments. Reshaping that does the same as before is said apart: code moved into new definitions, an argument
only passed on, variables renamed, a test left to a callee. Beside them, the paragraphs of the commit message
that name a part's definitions, and the sentences their comments gain; the code is folded below. Over the 111
commits: 138 parts; 1,396 sentences of what changed, in 99 reports, 8 of them no more than that a body or a
clause changes; 81 of reshaping, in 33; 101 paragraphs of a commit message beside the parts they name, in 67;
and 284 sentences that comments gain, in 65.
- **Rejected as the page's body: sentences.** The owner, on these pages, the same day: the worst version yet,
  no help in understanding the diff at all, and it must be visual. Each step had put text where a picture was,
  and the graph had ended up folded at the foot of the page. The sentences stay in the parts, below what is
  drawn; what a page shows first must be a picture of what the change does, and one particular to this project.

The lowerer's output drawn, the same day. Asked what a picture of a change to Shen/JIT should show, an agent read
the last 300 commits: a change alters a lowering rule, a value's shape in memory, a native path the JIT emits, the
runtime's parts, or a surface (primitives, instructions, exports), and each shows best on a specimen, not as
definitions. Of the three drawings proposed from that, the lowering rule came first. Each group of
functions lowered otherwise now carries a few of them, smallest first, up to four and 100 KB of code, the first
whatever its size: their code at both sides and their KLambda. The page draws one, its instructions in two lanes,
before and after, matched by what they do (the instruction, a primitive's or callee's name, and constants by
value), registers left out, since adding one renumbers the rest; nested code objects are compared in order and
drawn where they differ, a run that stayed is a line that opens on a click, and a strip above marks where in the
function the changes fall. In `56718fe6`, `shen.variancy` reads as two `newpv` becoming one `reserve-pvars` of 2
and a `pvar` each, and two `gc` one `gc-pvars` of 2: 4 instructions gone and 5 new, where a diff of them as
written, registers and all, removes 18 of the 21 and adds 19; in `f219b198`, a call of `shen-jit.builder?` gives
way to its body, which reads `shen-jit.*isolate*`. The JSON writer took a string a character at a time with `cn`,
quadratic in its length: 0.26 s for 47 KB, and `initialise-signedfuncs` is 150 KB. It writes bytes into a buffer
now, 0.4 ms for the same string, and so does the text of a stage 0 line. Over the 111 commits, 7 reports draw the
lowerer's output, 16 groups and 25 functions; the most code carried is 220 KB, in `56718fe6`, whose page is 609 KB.
Every page's script runs, through a stand-in DOM, and four of them were looked at in a browser, with the fixture's;
150 s for all, from 147 s.

The inventories and the tests' outcomes, the same day: the other two drawings proposed. Where
a change touches `prims.c`, `ops.h`, `value.h` or `vm.h`, the page draws the primitives with their arities, the
instructions with their operand counts, the object types and the VM's fields at each side, and for each changed
Shen file outside the tests the names it exports with their types, as a strip of cells, grey as before, green new,
red gone, amber changed, with what changed named below it. `6df35002` reads as 7 of 135 primitives gone, a type,
4 fields of the VM, and four files' exports, three gone whole and `http-listener` gaining `run`; `fa330d71` as
`bignum.shen`'s 45 exports and `bignum-typed.shen`'s 6. Over the 111 commits, 15 reports have grids, 47 in all.

Where a change adds cases to a test file of Shen, the page shows what each computes at each side. A case is a
top-level call, new to the file, of one of its own definitions with two arguments or more, or a let whose body is
one; a copy of the file prints, in its place, the value of each argument, and of each element of one written as a
list, thawing what it is given where that is a function of none, as a check would. The copy runs as the command that
loads the file after `eval` on a line of the Makefile or a test script runs it, its environment but
`SHEN_JIT_GC_STRESS` and its arguments before the file kept, from `build/` where it loads `../FILE`, the head's
tests over the head's build and over a build of the base made from `git archive` (1.6 s), the two built at once,
each with a 1 GB heap, in a process group of its own, and killed after 120 s at the head and at the base after four
times what the head took, from 30 s to 120 s. A value is paired with the data argument beside it, element by element
where both are lists of as many, and meets it where it is the same, or prints as the string expected, or where a
check that thaws expects `[error "M"]` of the error raised, or a string its message holds. In `2e31ce29`,
`(loop-read-after 3 1)` gave 218 at the base and gives 110, and `(loop-renamed 0 1 0 0)` 0 for 1, as its message
says; its store cases gave "integer overflow" before the index error. In `1b9ca3e0`, `mmap.read` of a relative path
failed at the base and reads the test file from `cd`'s directory. Rejected: leaving the file's earlier checks out,
as `tests/typed.shen` loads its module inside one; and following `(tc +)` within the file, which reaches only later
loads, as `load` reads a file with the typechecking it began with: a type declared for the helper the copy calls
lets it run under `-e '(tc +)'`. Over the 111 commits, 43 pages have outcomes, 308 cases in 57 files: of their 378
values, 70 are right at the head where the base got them wrong, in 24 commits, 84 right at both, 175 new, 9 the same
with nothing expected, and 40 not reached, none wrong at the head. A file the head cannot run says why: 9, in 7
commits, need the FFI's test library or are run by a harness or a script, not after `eval` (`fs`, `process`, `curl`,
`sqlite_http`, `layout_checks`). Where the base lacks the library a file loads, its cases read as new. 386 s for
all, from 150 s. With 120 s at each side and the builds one after the other it was 531 s: over the 44 commits with
cases, the builds took 61 s at each side, the head's runs 41 s, none above 4.6 s, and the base's 201 s, 120 of them
a base that `tests/isolates.shen` left waiting, and 25 and 11 s two that finished, with values the change fixed.

The script in Shen, and a server of the history, 2026-12-02, from a plan of the same day.
`tools/change-map.sh` became `tools/change-map-gather.shen`, a module over `lib/git`, `lib/fs` and `lib/process`: Git
is read through the library, files through `fs`, and make, the C compiler, `sh tools/tree-sitter-c.sh` and shen-jit
run as programs of their own, with lists of arguments, never through a shell. Two things joined `lib/git` for it:
`git.merge-bases`, for where a head leaves its base, and `git.export-tree!`, which writes out the base, and a head
that is a commit, where the script ran `git archive | tar -x`: the 844 files of 2e31ce29~1 in 0.14 s, from 0.10 s,
the same files. The fixture's report did not change. Over the 111 commits, 105 pages are the script's, 4 differ in
the temporary paths in error messages, and 2 in the order of the C files, read sorted now where `find` gave its own; `SUITES=1` keeps the Makefile's order where awk's hash gave
another. The builds the outcomes run had inherited the map's own heap limit, under which an older lowerer's stage 0
fails, as 4 of the 111 did: they run without one now, as a build does. A map takes 2 to 4 s, from 2 to 9 s, and 3 to
4 s with `SUITES=1`, from 8 to 9; the 111, 390 s, from 386 s, as the builds and the tests' runs take most of it.

`tools/change-history.shen`, which `make change-history` runs, serves the history at 127.0.0.1: main's first-parent
history, 200 commits a page, with its tags, the branch HEAD is on, the other local branches main does not reach,
folded, as there were 34, and the work not yet committed. A commit's subject opens its map, and ticking two maps the
run between them. One isolate, the worker, owns the queue and makes one map at a time, each a child shen-jit in a
process group, with a 4 GB heap limit and 15 minutes, `CHANGE_MAP_SECONDS`, which the gatherer keeps to. A map in an
isolate was rejected: an isolate's globals start unbound, so the kernel's reader fails there, and a map that crashed
would end the server. A page waits,
reloading every 2 s, with its place in the queue or the end of the log, and the map is kept in `build/change-history`
under the commits and a hash of the tools, and made again only when they change. The list takes 0.6 s, a commit's map
1 to 2 s, and the run of 2e31ce29 to 360d19c2, its base built and its outcomes run, 14 s. Rejected: a test of its own
over another fixture: `tests/change-map.sh` asks the server, at its end, for its repository's commit, whose outcomes
the plan wanted to see, and a reversed range, 5 s from 3.7 s.

The same day, the waiting page shows the steps a map has begun, as its log held only the
gatherer's last line: the 3 commits from b8f6831d waited 14 s with nothing to read. The server runs the gatherer with
`CHANGE_MAP_PROGRESS=1`, and it says each step on standard error as it begins, with the seconds since its start:
writing out the head, reading Git, the C, finding the tests' cases, the builds, each test file at the head and then
at the base, the generated files and the analysis. Made again, that range read the C in 3 s, then built both sides,
ran the cases and made the generated files in about 1 s each.
Without the variable it says nothing, as the fixture requires, which now checks three steps in the server's log.

Found on the way, and left to a change of its own: a handler of `lib/http/listener.shen` that recurses some 800
frames deep ends the whole process, on SIGSEGV or SIGBUS, in JIT code that loads through a stale value, where 600 do
not, and where the same recursion runs 1,000,000 deep in an isolate spawned directly, or under `shen-jit.finally`,
`shen-jit.on-error`, `shen-jit.call-target` or a global set there, two at once included. The history page, built in
the handler, did that. The worker builds every page now, and a handler only passes the request on and the answer back.

Typed code in the lowerer's view, the same day. The view compared what `make generated` makes,
none of it typed, so commits that change how typed code is lowered (`registers.shen`) read as the same code. Where a
change touches the lowerer, the port or a program lowered as a test, each side's own shen-jit now lowers its typed
code too: `tools/change-map-typed.shen` loads every module of that side's `lib/` and the typed programs among the
head's tests (the descriptors under `tests/typed` and `tests/bench` with `tc+`, as the tests' other modules run
their suites as they load) as a typed program's modules load, sealed and under `(optimise +)`, and writes each
definition the typechecker annotated as `shen-jit.code` lowers it, with its annotated KLambda, as stage 0 writes
its files. The base lowers the head's programs too, as a change to the lowerer shows best on the tests it adds:
in `2e31ce29` they were all there was, `loop-read-after` with one `word-move` fewer and `loop-renamed` with other
operands. The base's shen-jit is built in its archive (1.6 s), and the head's, for a commit, in its checkout, at
once; the two runs take 2 s each, at once: 2,736 typed definitions of the libraries and 230 of the programs at
main, 170 MB at most, under a 1 GB heap limit and killed after two minutes. The reader and the compilers of
patterns number variables as they go, and `defstruct` its tags, so one more definition at a side renamed every
later one, and two runs of one side differed in 1,026 lines; variables are renamed V1, V2 and on in the order
they come, tags lose their number, and none differ now. Where only registers differ, as in `loop-renamed`, where
matching with registers left out showed nothing, the page draws the instructions as written; `word-*`, `float-*`
and `fix*` are drawn as a kind of their own.

A module or program that does not load at one side is left out at both, and named with what stopped it, from
what its load printed: before `63bd4c0c`, which mends it, the base's lowerer met a partial function,
`float-call`, in six modules (`clock`, `fs`, `http/listener`, `http/server`, `process`, `process/io`) and in the two
typed programs that commit changes, whose functions read as changed or added at the head, as the kernel's
question whether to track it found nothing on standard input. Before `8e45c300` the base runs out of memory on
`tests/typed/mutual.shenmod`, which that commit adds: in 56 s and with 13 GB under a 4 GB limit, hence 1 GB, under
which it takes 16 s. A typed change gave up to 79 kinds of more and fewer instructions, in `521ea420`, a line
each: the report lists the eight with the most functions and the rest as one, which the page draws too, and a
group's changes come the largest first, six in the text and eight on the page, where they came by name, as the
first six of 40 did.

Over the 22 commits from `18f3283a` to `2e31ce29` that touch the lowerer, 10 now show typed code lowered
otherwise, 8 of which read before as the same code: `79204115` 131 functions with 329 fewer `word-move`s,
`521ea420` 413, `66f33e97` 67, `b0be87ad` 34 in another order, `d865a324` 28, `6158be40` 26 with 32 fewer
`word-move`s, `b710e40d` and `8af54d1c` one each. Of the 9 still the same, `b04cf73e` and `bba8e374` are
refactors, `18f3283a` comes before modules, and `e54e0cf5`, `13257742`, `887ca3b6` and `ff0f2187` change typed
code that only tests load, from a test that runs its checks as it loads (`tests/buffer_registers.shen`) or a
script (`tests/grammar_typed.sh`), which the map does not run. A map of one of them takes 3 to 11 s, from 2 to 4
s, and the fixture 6.4 s, from 5.1 s; it gained a typed module the change alters, a typed program that calls
it, lowered otherwise, and a module that does not load at the head. Found on the way: `rec-iface` failed on a
definition the change adds or removes that is called at both sides, as in `d28ea4b6`; it gives no interface
there now, which its callers take as no change of arity.

The typed code of the tests a change touches, the same day. Four of those commits still read
as the same code, as their typed cases are in test files the typed view did not load: `tests/buffer_loop.shen`
and `buffer_guarded.shen`, which `tests/buffer_registers.shen` loads under `(tc +)` and then checks, and
`tests/typed.shen`'s replaced definition. For each test file a change adds or changes, the map now takes the
command of the Makefile or a test script that loads it, as the outcomes do, or else that of the test that loads
it with `load`, and where that file or command has `(tc +)`, runs it at each side, at once, the base with the
head's copies of what the change touches under `tests/`, and writes the typed definitions made while the file
loaded as it writes the libraries'. A test runs in under 0.1 s. Such code is annotated only under `(optimise +)`,
as `buffer_registers` runs. A definition another file already has is left out, as `tests/typed.shen` loads the
typed programs again: `66f33e97` showed 28 of them twice. A run that fails at one side is left out at both, as a
module is; the names it records lose their struct tags' numbers, as the code's do, else `spot.%struct-tag` read
as added in `63bd4c0c`. Over the 22 commits, 17 now show code lowered otherwise, from 13: `e54e0cf5` 9 test
functions, five with five fewer constants and `fix+`s; `13257742` 7, with 6 fewer moves; `887ca3b6` 3, each with
the view's check before the loop; `ff0f2187`'s `typed-replaced-caller`, 6 instructions to 21, now a loop; and
`2e31ce29` and `79204115` gain 3 and 8. The other five: two refactors, `18f3283a` before modules, and `8e45c300`
and `63bd4c0c`, which name what their base could not load. A map takes 4 to 13 s, and `8e45c300`'s 30 s, as both
its base's runs run out of memory. The fixture gains a typed test file that a test a Makefile line runs loads.

What an outside review of the tools found, 2026-12-02, against `bdb70d07`. A step that failed with two children
started, two builds or two runs, left the other running: with an error planted after the base's and the head's
builds start, `make` and four `clang`s ran on after the map ended, and its cleanup stopped on "Directory not
empty", leaving the temporary directories and losing the error. Each child is now kept until it is waited for,
and cleanup stops what is left before it removes them. Two runs started at once were waited for in turn, each
up to two minutes, so the second could run four; they now share one end. A test that several of the files a
change touches lead to ran once for each unless they came together, as `dedupe` expects a sorted list; `firsts`
now. Calling error started at `sj_raise_value` alone, but `sj_raise_text_value`, through which `jit.c`, `ffi.c`
and `loader.c` raise, makes its exception itself, so what raised only through it did not show; it starts there
too. The history's list peeled every tag, and one whose object is gone or is not a tag stopped it with a 500; such
a tag now names nothing. Not taken: keeping the list, which takes 0.63 s for 200 commits; building the base once
for the outcomes and the typed code, as a build takes 1.6 s, beside the head's; and renaming only the variables
the reader made rather than each capitalised symbol that ends in a digit, as in Shen such a symbol is a variable,
and a constant would be renamed alike at both sides.

**Writing the source of a C function** (2026-12-12, macOS arm64, against `5cbbeacb`). With a 1 GiB
heap limit the map from `9cde2bf5` lost the C at both sides. `explode` in `check-roots.facts` copied
each suffix of a long definition. Reading its bytes once with `shen.str->bytes` and mapping
`n->string` over them kept all 765,421 bytes of the head's facts, identical to the original run
with 4 GiB. The writer's final semispace fell from 2.87 GiB to 67 MiB. Writing the unescaped spans
directly saved about 14 ms more over six runs on a busy machine, too little for a second escape
loop. A function containing a 16 KiB comment exhausted 64 MiB before and now fits.

**Comparing generated code** (2026-12-12, macOS arm64, against `5cbbeacb`). On the map from
`9cde2bf5`, comparing 4,633 functions took 360 ms of CPU. Keeping each line as text and parsing
instructions only where the code changed and the KLambda stayed took 176 ms. Indexing each side's
code and forms by name, keeping the first definition, brought that to 46 ms. One splitter for paths,
lines and tab fields, keeping empty fields, took 47 ms. These are medians of six alternating runs
of the prototypes on a busy machine, with the inputs already gathered. The full reports for that
change and for the last commit alone matched byte for byte.

**Reading long C definitions** (2026-12-12, macOS arm64, against `5cbbeacb`). The Shen reader
copies suffixes of quoted strings. Write the source and tokens in pieces of about 256 characters,
keeping escapes together, and join them when building the entries. Single strings from earlier
maps still work. A 16 KiB C string literal including the text `c#34;` survives both ways through
the writer and reader under 64 MiB. The writer walks a long token by bytes as for the whole source.

For the change since `9cde2bf5`, producing JSON from gathered inputs took 2,306 ms of CPU before,
1,821 with the generated code comparison above, then 1,023 with shorter strings. Collections fell
from 117 to 21. For the JIT change since `34f843b5` the times were 1,782, 1,660 and 850 ms, with
113 collections down to 19, though final semispace grew from 181 to 251 MiB. Medians of four
alternating runs of the prototypes on a busy machine. With either format the two reports matched
the originals, 341,460 and 204,390 bytes.

**Refreshing change history** (2026-12-12, macOS arm64, against `5cbbeacb`). A commit fixes its
first parent. Remember the file count by commit in the worker once the tree comparison succeeds.
At 400 counts, two pages, start over on the next miss. Tags, branches and which maps have been made
are read on every visit. Nothing from the count table goes to disk.

Rendering the first 200 commits directly took 297 ms of CPU before and 286 with the prototype
on the first visit, then 280 and 98 ms per refresh, medians of six alternating runs on a busy
machine. No gain expected on a first visit. Visiting three pages and returning to the first gave
identical HTML through eviction. A failed comparison left the table empty. The server fixture
also checks a new tag, the file count and the completed map on refresh.

**Memory while building the map** (2026-12-12, macOS arm64). Reading C definitions in short
strings moved a collection into `dedupe`. For the JIT change from `34f843b5` to `5cbbeacb`
it caught 50 MiB live, 44 MiB in pairs, as `remove` copied the list for each distinct area. This
grew the semispace to five times the live size, though the live heap at exit was still about
14 MiB. When the collector sees those copies depends on the starting size of the heap.

Each file's records share an area. Take it once per nonempty file on each side, in order. This
leaves at most 634 names to deduplicate instead of 23,524, with the same 194 areas. Peak resident
memory fell from 320 to 211 MiB with little change in CPU time. A separate dictionary of names
gave no clear advantage. Compare prefixes and suffixes directly by byte, slice and measure text
without `explode`, and finish the generated code comparison before building the two indexes.

With all three changes the JIT map took 565 ms of CPU instead of 688, peak resident memory
209 MiB and final semispace 169 MiB instead of 252. The mixed map from `9cde2bf5` to `5cbbeacb`
took 714 ms instead of 841 and peaked at 248 MiB instead of 339. Medians of six alternating runs
on a busy machine with the inputs already gathered and the default starting size. Both JSON
reports matched byte for byte under a 48 MiB heap limit, where both previously failed. The fixture
checks 8,192 functions in 256 C files under 32 MiB.

**Showing the end of a log** (2026-12-12, macOS arm64). Under a 64 MiB heap cap the history
server ran out of memory splitting 4,096 lines of 16 bytes each, and escaping one 21,000-byte
line for HTML. Splitting copied every suffix, then counted the remaining lines repeatedly.
Keep the same bounded file read, count back 20 newlines and take one slice. A final newline
still leaves an empty field. Write HTML into a buffer instead of calling `explode` and joining
the escaped characters. Both cases fit now. The history pages and tool fingerprint matched
the originals byte for byte. Using a buffer for every join saved about 2 ms computing the
fingerprint but made little difference to rendering the pages in four rounds, so we left
the other joins alone.

## Allocating fewer lists and lookup keys (2026-12-13)

The index now stores a set of destinations per origin. Each lookup
used to build a string from the two names and a vertical bar. Apart
from copying the names, that made a call from `a` to `a|a|a` look
reachable whenever `a|a` could call itself. Missing dictionary keys
now take the default directly through `shen-jit.dict-find`.

Each walk has a private vector of five lists. Adding a fact updates
one slot instead of rebuilding the five-element outer list. A record
still receives ordinary lists in the same order. To keep the first
occurrence of each key, lists of eight or more elements use a dictionary.
Repeatedly removing the head from the tail worked well for short lists
but copied a quadratic number of pairs for long lists of distinct keys.

Separate arm64 allocation counts for the JIT-only and full reports
showed the following effects. Each middle row starts from the baseline.

| Version | JIT-only small allocations (MiB) | Full small allocations (MiB) |
| --- | ---: | ---: |
| Baseline | 385 | 473 |
| Reachability sets | 368 | 456 |
| Private fact buckets | 370 | 454 |
| Direct lookup and deduplication | 344 | 427 |
| All four changes | 314 | 392 |

With direct lookup and deduplication alone, full-map peak RSS rose by
about 15 MiB on each machine. With all four changes each map needed
one fewer collection on arm64 and peak RSS fell on both machines.
Medians of seven shuffled runs in fresh processes after warmup, on
macOS arm64 and Linux x86-64. Timings cover reporting from saved inputs,
excluding gathering the inputs. Each JSON report matched its baseline
byte for byte.

| Report | arm64 CPU (ms) | arm64 peak RSS (MiB) | x86-64 CPU (ms) | x86-64 peak RSS (MiB) |
| --- | ---: | ---: | ---: | ---: |
| JIT-only | 362 → 339 | 186 → 160 | 468 → 439 | 189 → 163 |
| Full | 471 → 447 | 220 → 201 | 594 → 568 | 217 → 194 |
