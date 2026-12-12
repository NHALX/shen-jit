# Results, proofs, contracts, regular expressions and codecs

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## A result library, and `let-ok` over `bind` (2026-11-16 to 18, Apple M3 Max)

`result.let-ok` expands to `bind` with a typed continuation. Library-specific result types are synonyms for
`result.t` with their own error types. Standalone `declare` must spell the expanded type because it runs
before synonym expansion. The constructor and search decisions are recorded under "Managed structs".

- **Rejected: results as lists.** The list proposal preserved untyped matches and took I/O clients within
  5% of their old inference counts. It retained two-way rules, allocated two cons cells for one payload and
  exposed the three-element type's unification with an arrow.
- **Measured with list outcomes.** Over four alternating rounds a 1 KiB response sent to memory cost
  1,108–1,135 ns before and 1,118–1,133 with `bind`. Sealed, it cost 1,054–1,078 and 1,067–1,093.
  A 50-chunk response took 23.7–24.0 to 24.1–24.8 µs open, and 21.4–22.2 to 21.7–21.8 sealed.
  Sealing lets the continuation inline where it is applied.

## Rejected: left rules guarded by an occurs test (2026-11-16, Apple M3 Max; rejected 2026-12-05)

Two-way result rules multiplied retries on malformed typed clients. An occurs guard cut the HTTP and two JSON
cases from 13.7 million, 21.0 million and over 200 million inferences to 10,408, 13,462 and 51,647.
Equality rejected nested patterns and a cut did not stop earlier structural alternatives. Generic rules
reduced 35 clauses to seven and the `interpreter` client, after loading I/O libraries, from 787,654 to 455,535
inferences (359,479 with no left rules). A kernel `lr-rule` guard reduced the 12-program total from
1,853,050 to 1,533,113. Set aside because guards removed valid proofs involving expression premises,
open subjects or a user rule reading the hypotheses with `ctxt`.

Rejected on 2026-12-05 as not equivalent to the rules it guards, so it could break compatibility. A guard
only removes proofs, so whatever it accepts the unguarded rules prove, but it is not complete, and with `!`
in the search it changes answers both ways: a proof it removes may be the one a cut committed to, and the
search then goes on to accept a program the unguarded rules refuse. Results and options have been structs
since 2026-11-17, so a guard would now sit in the left rule `pattern-left` writes in `src/port/struct.shen`
for every `defstruct`, and the programs it refuses would include users' own types, not only library clients.

## A subprocess's failure as one error (2026-11-16 and 18, Apple M3 Max)

`process` uses `(:result.err (@p Error Reports))`. An early failure has an empty list and a single-child
operation has one report, so typed clients can use `result.let-ok` throughout. Keeping the partial result
alone would require a value for launch failures. Putting the reports in `io.error` would make a general I/O
type carry process-specific data. The process and Tree-sitter application tests cover the new shape.

## Signals passed on to a child's group (2026-12-04, Apple M3 Max)

- **The problem.** A child started with `[group true]` is in a process group of its own, so the Ctrl-C and hang-up
  that a terminal sends to its program's group never reach it, and neither does a SIGTERM sent to the program. The
  program ended at once, as scripts take those signals, and the child kept running. `process.run` and pipelines group
  each child by default, so this was any script waiting on a child; `make change-history` left its map's process, with
  up to 15 minutes and a 4 GB heap, running after Ctrl-C stopped the server.
- **Done.** The POSIX adapter keeps the groups it made and has not reaped in a table of 1,024 slots, and installs,
  before its first group, a handler for SIGHUP, SIGINT and SIGTERM that sends the signal to each of them, then calls
  the handler it replaced, or restores the default and raises the signal again, so the program still ends by it. A
  signal ignored when the first group is made stays ignored and is not passed on. A child that runs Shen/JIT passes it
  on to its own groups in turn. About 65 lines of C. A group leaves the table before its leader is reaped, so a signal
  cannot reach a reused group ID. At the REPL, whose handler is there first, Ctrl-C reaches the groups and then
  interrupts the input, as for a child in the terminal's group.
- **Checked.** `tests/process.py` starts a grouped child, sends each signal to the program alone, and expects the
  program to end by it and the child to be gone; a SIGHUP the program ignores leaves both running. Against main's
  adapter the first check fails: "a grouped child outlived its parent's SIGHUP". `make test-process` takes 5 s.
- **Rejected: scripts catching Ctrl-C and SIGTERM as the REPL catches Ctrl-C,** so that scopes would clean up. Every
  loop of every script would then test for an interrupt, as compiled code does once the REPL catches Ctrl-C, for the
  few programs that hold a grouped child. **Rejected: Linux's `PR_SET_PDEATHSIG`,** which needs code
  between `fork` and `exec`, where the adapter uses `posix_spawn`, and which macOS does not have. **Left as it is:
  Windows,** where a new process group does not receive the console's Ctrl-C. A console control handler could end the
  jobs, untested here and without a client there.

## Formulas over the integers (2026-11-23, Apple M3 Max at load 2 to 4, Z3 5.3.1)

- **Built:** `lib/smt.shen`, which tells whether formulas over the integers can hold together: 550 lines of code with the check of its
  proofs, Shen alone. It is for conditions on typed code, the entry after this one.
- **No SAT core, and no Z3.** Conditions ask about small conjunctions, so a search that splits one `or` at a time is
  enough: a query of five facts takes 14 µs. Z3 was tried first, behind a type rule, through four C functions, and
  worked. It would have to be installed to typecheck a program, and its releases could change what typechecks.
- **Difference logic alone, rejected.** It has no `Start + Count <= Length`, the check that buffers make most. Fourier
  and Motzkin's elimination, with bounds rounded down, takes it, and gives proofs that are sums of rows. Simplex, not
  tried, would make fewer sums and take more code. No bignums: an overflow raises, and the answer is then unknown.
- **The order of elimination.** The unknown that adds fewest rows was eliminated first, also where that loses integers: of `i = 4q`, `e = 4r`
  and `i < e`, the rows for `q` and `r` went, and with them that `i + 4 <= e`. An unknown with no multiple in its bounds on one side, or in
  an equation, goes first. Of 60,000 formulas, 539 were unknown and 225 are, of which 29 and not 103 have no model. No slower: 100 unknowns
  in a chain 5.3 ms against 6.2, 100 bounded pairs 45 against 56.
- **The search is not trusted.** `check` tries every model, and checks every proof, before it gives it. What an answer
  rests on is reading formulas into rows and the check of a proof, the second typed and 139 lines with its types. The
  check stopped three bugs of the search as it was written: what a proof used left out the propositions; steps were
  kept up to the last one made, and not to the one that refuted; and rows kept their numbers when a proof was moved out
  of a case. A fourth, a coefficient of 0 that was kept, did not end, which generated formulas showed.
- **Its struct rules are precluded.** Once loaded, each was tried wherever a type was open: a function that binds a call by
  `let` took 12,534 inferences with them in scope and 2,167 without.
- **Not faster, though it could be.** The 112 queries of three typed test files have 6 facts at most, and take 1.0 to 1.4 of the 5 to 13 ms
  that a file loads in, mostly the first. The greatest of ten numbers, or six pigeons in five holes, end the budget, in 0.2 s at most. Leaving out
  facts that share no unknown with the question, learning from cases, and choosing an unknown again when the first integer tried does not do were not tried.
- **Checked:** 580 generated formulas against every value of a box; 213 tries of a proof where a formula it needs is gone and the rest
  can hold, which must fail. Apart from the suite, 60,000 formulas against Z3 (`make test-smt-z3`), with no answer that differs and under 1% unknown.
- **Left out:** products of unknowns, and any fact that an overflow elsewhere makes unknown: a bound near 2^61 beside two others ends the query.
- **Unit propagation, satisfied choices and cached elimination** (2026-11-27, Apple M3 Max, A/B against `main`). `open-choice` now walks `facts.choices` directly, skips choices that already hold under `facts.props` or `facts.rows`, and counts open disjuncts so 0-open conflicts and 1-open unit choices run before calling `refute`. Branches that add no rows reuse the parent's `refute` result; branches that add a row directly contradicting another close in one step (`quick-refute`), as does `add-lines` via `opposite-contradiction` and non-allocating `negated-terms?`. `lib/smt-proof.shen` is unchanged (+113 lines in `lib/smt.shen`). Interleaved 5-round medians: `refine-generate.run-wide` 1,078.5 to 891.8 ms (0.827), `refine_bytes` 97.3 to 81.7 ms (0.840), `tests/refine.shen` 1,243.4 to 1,156.0 ms (0.930), `refine-generate.run-patterns` 1,304.8 to 1,231.7 ms (0.944), `tests/smt.shen` 116.2 to 113.2 ms (0.974), `smt-z3` (3,000 queries) 132.9 to 130.6 ms (0.982). On direct `smt.check` cases: 3-hole pigeonhole (20 runs) 28.9 to 3.6 ms, 4-hole pigeonhole previously out of budget now proved `unsat` in 11 ms, 18 subsumed choices (50 runs) 2.9 to 0.79 ms, 20-step propositional chain (50 runs) 5.1 to 2.1 ms. Checked with `make test-smt` and 40,000 generated queries against Z3 5.3.1 (0 differences).
- **Choices that hold, split where no integers are found** (2026-11-27, Apple M3 Max, against the commit above, in budget spent, which counts sums and cases). Passing over an `or` that already holds lost models: where the rows left had rational solutions and no integers were found, `main` had reached a model through the row of another part. Over 12,000 generated queries of 8 to 18 formulas (seeds 7, 11, 12 and 13), 3 `sat` answers became `unknown`, and 3 of `make test-smt-z3`'s 3,000 at seed 23. Now, once no choice is left and the rows are stuck, each such `or` is split, one at a time, and its cases split no other: all 6 answers are back, for 6.6% more budget over the 12,000 (175,770 to 187,338), 1.1% on `smt-z3` at seed 7, 8 more on `tests/refine.shen`'s 121,357 and none on `refine-generate.run-wide`. Splitting them as `main` did, each under the last, brought the answers back too but cost 13.6% (199,662), and one query found `sat` in 1,057 ran out of budget again; one at a time it takes 9,160. Tried and left: ties between choices with as few open cases go to the newest, as `open-choice` walks them newest first, where `main` took the oldest. Taking the oldest cut `tests/refine.shen` from 121,357 to 73,350, the 4-hole pigeonhole from 7,356 to 3,133 and a generated query from 77,264 to 1,675, but raised `refine-generate.run-wide` from 83,583 to 131,291. `tests/smt.shen` now proves the 4-hole pigeonhole within the default budget, in 10,429, where `main` runs out even of 200,000.
- **Analysis tools over `datalog` and `smt`** (2026-11-29, Apple M3 Max, `main` `b710e40d`). Built `tools/scan-bytecode.shen` (`tools/scan-bytecode.shenmod`) and `tools/check-opt.shen` (`tools/check-opt.shenmod`) to replace manual bytecode dumps and ad-hoc edge-case checks during optimization and review work (motivated by the typed buffer-loop hoisting review), with no runtime or lowerer changes. `scan-bytecode` uses one shared instruction-successor function (`insn-succs`) for forward flow and CFG extraction—tracking entry arities, a 3-bit Boolean guard lattice (`{true, false, non-bool}`), active handler stacks, and closed-load-set sealed targets—and derives loop nesting by CFG dominance over `(Entry, PC)` states. Confirmed loops and call reachability follow intra-procedural bytecode and closed-load-set sealed Shen bindings only; open calls, unresolved sealed calls, direct foreign `float-call1/2/3`, and computed calls (`call-value`, `tail-call-value`, `shen-jit.apply`) stay visible and propagate upstream via `fn-reaches-unresolved`, `fn-possible-unresolved`, and `fn-complete?`. Possible loops use the same dominance and enclosing-loop nesting rules on the candidate-resolved graph (`possible-loop-heads` for deduplicated summaries, `possible-loops` retaining supporting sites and call kinds). Reads loaded functions, `-m` modules under `SHEN_JIT_PATH=lib`, and single-file or full 24-file stage 0 `.sbc` load sets (keyed by outer `defun` name, handling `MIN_FIXNUM` and floats; full stage 0: 1,467 functions, 69,615 instructions, 213 confirmed loops, 0 possible loops, 3 open calls, 0 unresolved sealed). `check-opt` wraps `smt` with vacuous-assumption detection, `rewrite-safe` (establishing normal-return equivalence and Boolean agreement over symbolic bounds `[-m, m - 1]`; error identity and ordering still need a separate check), `preserves`, `implies`, `equiv`, `same`, `in-range`, `fixnum-safe`, and unknown-preserving `max-valid`/`min-valid`. On `buffer.u8`, `check-opt` catches `start + at` overflowing where `at < end - start` raises a range error; on `buffer-loop.with-ends`, `scan-bytecode` includes inner loop 17 in outer loop 10's 22-op cycle while dropping error-formatting paths. Self-contained suites: `tests/scan_bytecode.shen` (197 checks in `test-datalog`) and `tests/check_opt.shen` (37 checks in `test-smt`).
- **Which error a rewrite raises, in `tools/check-opt.shen`** (2026-12-04, Apple M3 Max). `rewrite-safe` proved that
  two expressions raise in the same states, and left which error each raises to a separate check, as its comment said.
  `same-raise` is that check: each side is its guards, `[Cond Error]` pairs checked in order, and one formula asks
  whether a state has the first failing guards of the two sides give errors that differ, so it is proved, vacuous or a
  counterexample, as the other checks are. `guards-ok` gives a side's `[and ...]` for `rewrite-safe`. Two guards with
  different errors swapped give a counterexample, and are proved where both cannot fail: `0 <= at` and `at < len`
  once `len >= 0`. 9 checks in `tests/check_opt.shen`, 46 in all.
- **One loop-nesting rule set for both modes in `tools/scan-bytecode.shen`** (2026-11-29, Apple M3 Max, against the commit before, `simplifications` `421342c7`). The separate confirmed and candidate loop-dominance and nesting rules became one set parameterized by `Mode` (`confirmed` / `candidate`), the candidate mode gated on `maybe-back-edge`, so that a function with no uncertain back edge pays nothing more: -56 lines. Checked with `make test-datalog` (197 scanner checks), `scan.report-stage0` (1,461 functions, 68,408 instructions, 209 confirmed loops, no possible ones) and `scan.report-sbc` on `shen-jit.sbc` (no confirmed loops, 51 possible ones).

## Conditions proved as typed code is checked (2026-11-25, Apple M3 Max at load 2 to 4)

- **Built:** `lib/refine.shen`, which gives functions conditions and promises, and conditions names, and has typed
  code prove them: 1,635 lines of code, with `refine-walk.shen`, which walks that code, and `refine-prove.shen`,
  what it makes of it for `smt`. The only change outside `lib/` is in the port, a call around each check, which gives
  the form to evaluate besides, and the same around what `input+` reads.
- **`define-checked`** is `define` with `{requires P ...}` and `{ensures Q ...}`, of names that the signature has, `{X
  : fixnum --> R : fixnum}`. It was `refine.define`, with `(X Y) where P --> R where Q`, which gave `where` and `-->`
  a second meaning each and took names apart from their types. The reader gives `{`, `}` and `:` as symbols already,
  so only the names are taken out. In a namespace the two words would be its own, so a syntax handler protects them,
  as `deflayout`'s fields are. Not `define` itself: it would put a source form before a core one, and change how code
  that has nothing to do with conditions is read. Not `define-proved`, as under `(tc -)` nothing is.
- **The kernel checks what was written, and then that is walked as it would run.** Each expression is a term, and what
  is known is a list of formulas: the condition, what the clause's patterns are and that those before it did not
  match, the test of an `if` in its branches, what a call promised after it. What a call needs is asked where it is.
  What is learned in a part that may not run is known after it as an implication, and arguments know only what was
  before them all, as they run in any order.
- **Rejected, after it was built: facts through the type checker.** A `where` guard is a hypothesis there already,
  which a rule reads with `ctxt`. The test of an `if`, what a `let` binds and the clauses before are not. So what was
  checked of a form had markers for those, `(let V (type (type 0 never) (known P)) E)`, where a datatype's rules added
  P to the hypotheses, and one for what each call needs; what was evaluated had none, and the calls that were proved
  were found in it again. A refined type was a type, with rules for what is of it. With contracts from elsewhere and
  products, below, that was 1,916 lines, where this is 1,635 with both. 60 functions took 92,537 inferences and
  14.8 ms, where this takes 42,664 and 10.0. As each marker costs, a plain `define` of each had none, and knew its
  guards alone, for 42,294 and 5.8; it knows as much as any now, for 42,534 and 7.3.
- **What three reviews found of it,** by agents told to break it, after the suite, planted bugs and 100,000 generated
  functions had not: programs that proved what was not so, of 23 kinds, then 15, then 13, and an outside one six more.
  Most came of asking a type checker. The variables of a pattern are not its own, what a `let` binds has a name that
  another may have, a pattern written again is what it matched, a rule such as `X : any` looks at nothing in a term,
  and a check that goes back leaves what it marked. Each fix was a transformation of what is checked, and what is
  checked and what is evaluated had to be walked alike. Their programs are in `tests/refine_sound.shen`. **First the
  markers were in the source,** which what is read and never checked believed, as did a program that wrote one.
- **What it could do that this cannot:** a refined type inside another, as `(list natural)` or `(natural --> fixnum)`,
  a pattern's variable that a datatype's rule types, and a lambda's argument by the type wanted of it. A list's
  condition is said of the list now, by a predicate, and a refined type in a type is an error.
- **A refined type is a name** for its base, as a synonym, and for a condition on a whole argument, result or field of
  a struct, and so joins what a contract requires and ensures, in a plain `define` too, which tests it. A struct's
  constructor and setters test nothing, as `defstruct` made them, so they are for direct calls alone, and `(fn
  lamp.make)` is refused: a generated function that was given one found that nothing tested it.
- **A term's type is found again,** from signatures and from what calls are given, as the kernel says that code is
  typed and not how. It is a type that the value is of, whatever the kernel took it for, as a program may have a rule
  that a fixnum is a number. So what a variable in a function's type stands for is of all that the call is given,
  unknown if the type of one argument is, and in no function or vector that the call gives, which may be given more.
  What holds of a value's type only is asked of it: which of two readings `=` has, and whether what it compares may
  change. Four of the holes below were here.
- **Not proved is an error at once,** which names the function and its rule, the condition alone, and values for which
  it fails, or says which call may be another each time. A condition that calls a function with one must be proved
  where it is, as the test that F makes of it would otherwise raise.
- **Where nothing is read, nothing is assumed.** A Boolean that cannot be read is true where it is known and false
  where it is needed, the other way round under `not`. A call that is not declared pure is another unknown each time.
- **Conditions are tested where they are not proved,** by the function under its own name: in calls from untyped code,
  through `fn`, and checked before F had the condition. Typed calls that were proved are tested there too, or go to
  F's body.
- **A contract is in force as the type of its function is.** It is its function's once the definition was evaluated,
  until another is, as told by its source, which tracking it keeps, or by its procedure where there is none. An
  expression, which is evaluated at once, is checked by those. So is a definition, but by the contracts of what is
  defined after it in its file, as by the types of that: the port gives each form with all that is read with it. First
  it was from when it was read, so that a file that did not read left its contracts on the functions that were there,
  and a plain `define` left that of the `define-checked` it replaced; 6 of 14 sequences of files written to try it
  went wrong. Then it was once the types were declared, which another file does too: a definition that was refused was
  believed by the next file that defined the function. A `refine.type` of a struct's field is as the struct was made.
- **Each contract that a function has had has a body,** so that what was proved of one does not run what needs
  another, made once a definition that may call it is checked. Its name is a `gensym`. It was `F.%body`, and a program
  that named it was refused, as the outside review found not everywhere. What is checked is told from a plain `define`
  of the name by a stamp in its first clause, which says what was read with it: two definitions of one function in a
  file are each checked by their own.
- **A contract under `(tc -)`** is taken by a form that is evaluated after the definition. It was taken as it was
  read, and a macro took that of a function away as a `define` of it was read.
- **A term is read in four ways,** each with a name of its own: as an integer, by its place among numbers, as which
  thing it is, and as true or false.
- **Numbers by order, as integers.** What is true of an order of finitely many numbers is true of integers if those
  that are written are far enough apart for every other to fit between two. So the solver needed no strict bounds
  between fractions. Shen/JIT compares integers with floats exactly, without which there would be no order. Arithmetic
  is not read, as floats round. A float that is no number has a proposition that says so, under which every comparison
  is false, and two of them may be equal, as `=` is true of one object.
- **Symbols and strings are integers too,** each constant its own. `=` of lists and pairs of these and of numbers is a
  proposition, and by parts where both are written. Of anything else it is another each time, as the elements of a
  vector change.
- **A pattern matches what is equal to it.** 1 matches 1.0, which is `=` to it and no fixnum, and 9007199254740992 a
  float that is no less when 1 is added. So a number in a pattern says of what it matched that it is equal, as a
  variable that is there again does. The kernel takes a pattern that is written again in the action for what it
  matched, unless a `let` or a lambda has one of its names, so that is what it is read as, and of one with a variable
  twice only its type is. A float that is written is not the fixnum that it is equal to: 25 and 2.5e1 were one term,
  and one key.
- **What a pattern's variable is may change.** The kernel puts `(account.balance A)` wherever the variable of
  `(:account balance <- B)` is written, in a closure too, so a guard of B says nothing of B in the action. Where a
  pattern is in a vector, a mutable field or a pattern of one's own, an occurrence is another value each time, of
  which what the field's reader promises is known. **Rejected: to bind it once in what is evaluated,** which would
  change what a program does as it is loaded with `refine`.
- **Terms that double are named.** Each `let` that is used twice, a definition in an argument of itself and an `if` in
  the test of another doubled what was read: ten nested clamps did not end. What has over 100 parts is a name, equal
  to what it is.
- **Nothing is kept that only what was asked names.** The terms of what a call needs were kept once it was proved,
  with what is so of them, and so were those of a `freeze` or a lambda: five reads of masked indices ran out of
  budget. They go, and what is known of a value does not say of what it was made.
- **A promise `(= R P)` is a definition,** read in place of the call, in conditions too, at most 100 times for one
  call, for what they cost. What `refine.trust` says holds whatever the arguments, so that a length that may be
  negative is said to be nothing.
- **A shift and a mask by a constant are division:** `(shift-right A 3)` is `R` with `8R <= A < 8R + 8`, and `(bit-and
  A 7)` is what is left over. `fxremainder` is tied to `fxquotient` the same way. These are terms of the prover's and
  not `refine.trust`s, as a trust cannot raise 2 to a power. A left shift is a product for what fits in 24 bits:
  between the bounds at which it loses none, sums of two rows leave the fixnums, and 47 of 10,000 generated functions
  that had loaded were refused. `lib` has about 50 constant shifts to the right and 40 masks.
- **`element?` of a list that is written** is the `or` of its equations; of any other it is a value of its own.
- **Unsound on the way, of no checker,** each accepted by a suite that passed, and what found it. Promises that define
  each other in a circle, by functions that only raise, made one call two things, and three different pairs were
  impossible, as `(bit * fixnum)` was read as `bit` (about 90 definitions written by hand). `(fail)`, and what `(where
  G E)` gives as an action, were taken for what the function gives; `fail-if` is a retry only at the head of a `<-`
  clause's action (a review, and what the kernel makes of `<-`). `((fst P) X)` was read as a call of a pure function,
  `=` of what changes, and 1 and 1.0, as the same each time, and a field as of its type in what is no such struct (a
  review). What is taken by name was known of a program's own, as `span.make`, or `buffer.length` where a program has
  a `buffer` (a review). What a function with some of its arguments is given was known to have been evaluated, which
  the lambda that the reader makes of it does not do (the outside review). `refine.type any X : A where true` made a
  fixnum an octet (a review).
- **And in this, as it was written:** a call's result was of the type of its first argument (`(pick 1 2.5)`), an
  argument whose type is not known said nothing of what the others are, and what `(twice (later-of 0))` gives was a
  fixnum as 0 is. A pattern written again was what it matched where a `let` had taken its variable, if only to be what
  it was, where it has a wildcard, and where it is there twice. A member of a union that nothing is of made the rest
  of a function impossible. A `let` of `5` was the constant, and one of `if` the form. A plain `define` tested
  nothing, as one that is given to a function must. An expression called a body that its file defines after it.
  Reading the code found seven, random typed programs, in which each expression's type and term are compared with its
  value, two, and earlier programs, the generators and the sessions one each. 48,000 of those programs, with 534,000
  values and 514,000 terms, break nothing now; with any of seven faults planted in the types they break 18 to 170
  times in 1,600. As that check was first written it compared no term that has an argument in it. **Why no generator
  had shown them:** they called no polymorphic function with what differs, wrote no pattern again, and bound no name
  that a `let` should not.
- **What a fourth review found,** by an agent told to break this design, who read its code and its guide: 13 programs
  that proved what was not so, and seven that failed or ran something else. The kernel compiles a definition without
  `protect`, so `(protect X)` is the value of X, and what is in one runs; a `let` or a lambda may bind a constant, or
  a form, which the kernel then puts wherever that is written, in a pattern too; a pattern is written again as `=` has
  it, as 2.5e1 is 25. A lambda that the reader makes of a function with some of its arguments works them out at each
  call, so `(fx+ (cell.m C))` is not the same each time, nor is `(= V)` of a vector, nor a lambda or an argument that
  a pure function is given. A field was known by its type as it is now, where its constructor tests it as it was; it
  is known by its reader's promise. A refined type over a triple was its first element; `input+` was checked by the
  kernel alone, so that what it read made a struct with a field that is not so; a `cond` that a rule types was a call;
  a file that a side condition loads cleared what was known of the one being checked; a program's own `refine.valued`
  was a term. And: a condition with a function given some of its arguments raised as it was tested, as no reader had
  made a lambda of it; a result written as a function in brackets, or as a synonym, made one of a single argument; a
  definition under `(tc -)` left its old body to what was proved after it, which now calls it; a struct declared after
  what makes one gave a body that was never made; a refined type without its parameter failed in `refine`. Loading
  20,000 numbers in a list took 2.1 s, as the type of each tail was found again, and takes 0.1, and products, below,
  could take a minute where a condition did not follow. Left as they are, and said in the guide: a guard is believed
  in a rule of one's own of a variable that is read again, a datatype may give `boolean` to other values, and what
  untyped code makes of a struct is believed. Of all this, 56 lines. After it, the reviewer's generator loaded 22,488
  functions of 80,000, called 25 times each, mine 3,162 of 8,496, and 1,200 sessions and 38,400 typed programs ran,
  with nothing broken. Of 96 faults planted in what the fixes touched, the suite catches all but three, which change
  how long it takes, or what nothing reaches: three cases were added for those it missed at first.
- **A check that did not run.** The generators compared what a function gave with its promise by a pattern on its
  definition, one token too short, which never matched: no promise had been checked in any run. It is evaluated from
  the contract now, and the suite fails if no function that loads has one.
- **Tried on the project's code:** of 13 functions of `lib/net` and `lib/hyperloglog`, with conditions, 12 were proved
  as this was first built. The other shifts an index of no known size to the left.
- **What was proved is tested all the same,** for as long as proofs may be wrong, until `(refine.test -)`. Of the
  third review's programs, 24 show a condition, a promise or a type that is not so in the code before its fixes. With
  every condition tested 20 of them raise. It had to be asked for at first, by `(refine.test +)`. What it costs: a sum
  of 10 million bytes five times takes 280 ms against 82, and 90 in a plain `define`, and 300,000 binary searches of
  60,000 pairs of bytes 70 against 50. A condition is tested whole, and which part of it failed is looked for then: a
  clause for each part took 322. A condition that walks a list walks it at each call. Asking for none is for one
  module, as a library would otherwise take them from the program that uses it. Left out: testing promises, which
  would cost a function that has no condition its tail calls.
- **What it costs to load.** A plain definition takes some 25 µs more once `refine` is loaded, and no more inferences
  to speak of: the typed client of JSON takes 12.8 ms against 11.5 without `refine`, and that of grammars 16.4 against
  15.3 where a plain `define` knew its guards alone. The types of functions are asked for once in a clause: asked for
  each time, they were most of it.
- **Checked:** `make test-smt`. 72,000 generated functions, 25,291 of them loaded, called with each of a box, testing
  each condition as it runs, and 4,000 random sessions of files, half of them with nothing that was proved tested,
  with nothing broken. 646 cases that load or must not, what the reviews wrote among them. Of 950 programs of the
  reviews and of earlier trials, those that load and did not, or the other way, were looked at: what is refused has a
  refined type inside another, or is a use of what was defined again. Each clause of `refine`'s was taken out in turn,
  and each guard: the suite caught 492 of 624. Cases were added for what the others showed, and some 30 lines that did
  nothing were taken out. It catches 539 of 581 now, and the others take longer, prove less, say less in an error, or
  guard against what nothing yet makes, as a `define-checked` in a library. The suite tests nothing that was proved,
  as a test hides that the proof was wrong.
- **Not run:** Linux, Windows and x86-64, where CI runs the suite. Nothing but the port's own files changes in
  `generated.sha256`.
- **Left out:** what a vector holds, conditions over all of a list, which would take induction, linking an integer's
  place among numbers to its value, and float arithmetic. Names that the reader makes are shown, as Y123, and a call
  of what was defined by a file loaded within the file is not seen as one, and tested.

## Contracts of functions made elsewhere (2026-11-24, Apple M3 Max, against the commit before)

- **`refine.contract`** says what a function that is there already requires, and what of its result is trusted, and `buffer/contracts` says it of ten of
  `buffer`'s. Before, each needed a wrapper. Calls keep calling the function, which keeps its own tests, so there is no `F.%body`, and no
  function is made.
- **A call that is proved still calls F,** as a contract from elsewhere has no body.
- **Whom it binds.** As a property of F it would bind every typed source loaded later, libraries among them, whose authors asked for nothing. It is for the sources
  of modules that require the one it is in, directly, as the loader knows. Not through others: a module that proves its own calls would bind all that use it. Type
  rules are seen through others, as they let code be typed, where this refuses it.
- **Conditions are typechecked** where the function has a type, as nothing else would: a misspelt one would prove nothing and promise nothing.
- **What is asked is what is needed:** over small arguments, each of nine functions gives something where its contract holds and raises where it does not. `offset-at`
  takes a count below 0, and its contract does not.
- **Tried on the project's code,** in a copy, each module requiring `buffer/contracts`: of 104 calls in nine modules, 18 are proved as they are, the rest being in
  functions that do not say what they are given. With contracts on seven loops of `net/dns`, `net/fragments` and `net/ethernet`, all the reads and writes in
  them are, and what is left is asked of their callers, whose numbers come from packets. Not proved there: that `(wire.dns.size)` is 12, which nothing says, and that the `xor` of
  two numbers of 32 bits has 32 bits, as only their sum bounds it.
- **Each module's contract is its own.** A function had one, so that a module that only trusted something of it removed another's condition, as the third review found. Those that are for a module hold there together.
- **Not for what a layout makes,** whose functions test what they are given: a module that required both could not have a layout, as nothing it wrote could prove what those need. The definition that `deflayout` made is let off,
  and not its name, as a program's own of that name was too, until the outside review.
- **and, or and sums of more than two** were not read in what a contract keeps, which no macro expands: promises, types and trusts. What a call needs was, being in code.
- **Rejected: proved reads that skip a view's tests.** A contract would name a second function, to be called where its condition is proved: over the storage, whose own test would still keep it in memory. In a typed
  program a byte read through a view takes 3.8 ns, 1.2 without the view's tests, and the hash of the TCP listener, HalfSipHash over a view of 16 bytes, 1,525 ns and 735. Programs gain little. With every test of `buffer`'s reads
  and writes taken out of `lib`, proved or not, a TCP connection and 128 KB takes 5 to 10% less (380 to 416 µs against 421 to 432), a connection alone as long (about 11), and five commands of `shen-git` no less. 18 of 104 calls in those modules are proved
  as they are. An active open from a table gains the most, 1.75 µs against 2.6 to 3.1, and by its hash alone: over plain bytes, every test kept, it takes 455 ns and the open 1.48 µs, which needs no proof.
- **Checked:** 27 definitions that must not load, for that alone; that the code of a function is the same with a contract and without; modules that are bound and that are not. 20,000
  generated functions, a quarter of which may call one with a contract from elsewhere, with nothing broken in 1,907,226 calls, and 24 bugs
  planted before the review, of which the suite caught 23, as this was first built.

## The size of a layout and the width of xor (2026-11-24, Apple M3 Max, against the commit before)

The two facts that conditions on the network code lacked.

- **A layout's size is a number.** `deflayout` leaves the length as a property of `NAME.size`, which `refine` reads the call as, also where a `let` binds it. A
  trust for each layout would have said as much, in every program that uses one.
- **`bit-xor` and `bit-or` of numbers of 8, 16 or 32 bits have as many,** as three more alternatives for each. Only their sum bounded them before. Any other width is not known.
- **The TCP listener's hash is proved,** as it was over a view, but for its types: the rounds of HalfSipHash, 16 reads and writes, each stored word of 32 bits, which failed at
  the first stored `xor`. A file of it alone loads in 7.6 ms.
- **What it costs.** Of 20,000 generated functions, none was refused that had not been, and as many ended for want of budget, 9, as this was first built.
- **Checked:** each two of 35 numbers, beside what 8, 16 and 32 bits hold among them, for `or`, `xor` and `and`. 104 definitions must not load, and one past a
  layout. The sizes of two layouts, one in a namespace, against what their functions give. As this was first built, 10,000 generated functions, with nothing broken in 954,747 calls, and 16 bugs planted, all
  caught.

## Products of unknowns in conditions (2026-11-24, Apple M3 Max at load 2 to 4)

- **Why:** of eleven programs written as examples would be, those that index by row and column, or have pages of any size, were refused: `smt` is linear, and a product of two unknowns was an
  unknown of its own.
- **Built:** 142 lines of code in `lib/refine-prove.shen`, and `smt.check-within`, a check with a budget of its own. `smt` stays linear, and proves what it is given as before. A product is multiplied out into
  products of names, each an unknown that is the same however it is written. A square is from 0.
- **Facts are added as a model breaks them.** `smt` is asked without any. If it finds a model in which a product is not as its factors' order makes it, those facts that the model breaks are added and it is asked again,
  up to 12 times. They are implications, such as that `F*R + R <= G*R` where F is below G and R from 0, for G another product's factor, 0, or a number that F is compared with, in both
  directions and for R from 0 and to 0. If none is broken and the model still does not multiply, what a product is where a factor has the model's value. So a function that has no products, or whose proof needs
  nothing of them, costs what it did, and the example in an error is one: where the model in the end is not, the error says that little is known.
- **Cases that cannot be are dropped first.** Each guard is asked about by itself, with a budget of 300 sums, and what is left is mostly one case, which the search need not try. Those of one case are added before the others, of which two at a time.
  With every case kept, eight products from 0 and a fourth dimension ran out of budget. If none can be, that ends the rounds, as the outside review said: 129 over the test file, against 150. `smt.check-within` took any budget, one below 0 as without end. After 200 cases in one answer, each is kept, as
  each is asked with all that is known: ten comparisons of products where a condition does not follow took 9.2 s, and thirty
  over a minute, which the fourth review found; ten take 0.3 s now, and sixty 0.8.
- **Rejected: all the facts from the start.** A three-dimensional index has 51 formulas then, and runs out of budget at once. **Equal arguments for products:** a pure function gives the same for the same, and each two products had a clause for
  it, which the order of their factors says already: 16 hard functions took 6.9 s with them and 1.4 without, most of which is starting. **Every fact at once:** 11.5 s against 2.2 for nine with products of many names.
- **What it proves:** an index by row and column in 2 rounds, by three dimensions in 3, and by four in 5; a stride, four bytes a pixel, a loop over rows; a grid that knows its size; pages, how many there are, and the column of an index, by a quotient and a
  remainder by a variable, whose facts were there already and had a product in them; areas, volumes and squared distances. Each typechecks in under 10 ms but for four dimensions, 40. The example of an area that does not fit is 4096 by 4096.
- **Not proved:** that A² + B² is at least 2AB, and what else takes the sign of a sum of products. An index whose products are of degree 4 has a fact only where its parts are written.
- **Cost:** thirty products in one condition that fails take 1.3 s, and of 600 generated functions with products in quotients and remainders the slowest took 1.2.
- **Checked:** each fact against 11 numbers for each of three, and 10,000 conditions made up over three unknowns, 2,584 of them proved, each so for every value from -4 to 4. As this was first built, 2,042 generated functions with products, called 602,397 times, and nothing broken, and
  49 bugs planted, of which the suite caught 45, the others changing only how long it takes. Where a product would leave the fixnums, the operation raises, and nothing after it runs: the proof is of what is left.
- **Not run:** Linux, Windows and x86-64, where CI runs the suite.

## Property tests and e-graphs (2026-12-04, Apple M3 Max)

- **Built:** `lib/prop.shen`, properties over generated values that shrink by their choices: a generator draws
  bounded integers, which are recorded, and shrinking deletes, zeroes and halves them and runs the generator again, so
  `map`, `bind`, `such-that` and lists shrink with no shrinker of their own. `lib/prop/smt.shen` draws inputs from
  formulas over `smt`. `lib/egraph.shen` holds e-graphs, with bounded equality saturation and extraction, and
  `lib/egraph/smt.shen` checks a rule over linear integer terms with `smt`. All Shen alone.
- **What a review found, fixed the same day.**
  - The shrinker took a choice on which the generator raised for one that showed the failure: with a generator that
    raises for 2 to 40 and the property "below 50", a failure at 44222 came out as the generator's error on no value.
    It shrinks to 50 now.
  - `prop.float` gave fixnums for 19 of 400 values, its edges written `0.0` and `2.0`, which the reader reads as
    integers, and never -0.0. Each edge is made a float now.
  - A value had at most 2048 draws, and a trial past that was dropped as a discard: `(prop.bytes 4000)` gave none
    longer than 1019 bytes in 300 samples, and a property "shorter than 1100" passed. Now 65,536, and past that the
    run raises; the same samples reach 3956.
  - Typed declarations: a result's shrunk value had any type, `prop/smt`'s models were declared as tuples but built
    as pairs, and `egraph`'s `extract`, `simplify`, `ematch` and guarded rules had none. A result is now
    `(prop.result A)`, and models and substitutions are read through `prop.smt-value` and `egraph.binding`. An
    analysis's data stays untyped, as `egraph.t` has no place for its type.
  - `egraph/smt` dropped the `?` of a pattern variable, so `?x` and an atom `x` were one variable, and `[- ?x x] -> 0`
    checked as valid. Pattern variables keep it now, in hypotheses and models too.
  - Neither suite ran in CI, whose matrix lists its suites itself.
- **Checked:** `egraph.simplify`, with 11 sound rules among them distributing and factoring, kept the value of 300
  terms that `prop` generated, at two points each.
- **Left as it is: the root of a union.** `union!` keeps the smaller id and puts the other class's nodes and parents
  in front, so merging a large class into a smaller id is quadratic: a chain of 8000 unions takes 0.051 s that way
  and 0.0016 s the other. Saturation mostly merges a new, small class into an old one, the cheap way.
- **The root of a union, since** (2026-12-05, Apple M3 Max, against the commit before). The root still keeps the
  smaller id, so that `find` gives a class's smallest, but each of the two lists is now joined with the shorter
  copied, which walking both together finds as soon as it ends. A chain of unions each merging the class into a smaller
  id took 0.051 s at 8000 and 0.21 s at 16,000, and now 0.00023 s and 0.00048 s; the other way it stays near 0.0003 s
  and 0.0005 s. Equal-cost nodes may now lie in another order in a class, which decides which one `extract` gives.
- **Used in the project's own tests.** `tests/lower_prop.shen` compiles generated typed functions (fixnum and float
  expressions, counting loops, loops that read and write views, `shen-jit.copy-bytes` in sealed loops) and compares
  each with its untyped compilation; `tests/lib_prop.shen` checks `json`, `buffer`, `word` and git's diff against
  oracles; `tests/egraph_prop.shen` checks `simplify` and rule checking against an evaluator.
  - It found that the lowerer's fold of constant sums, differences and products bounded them by an absolute value,
    `(- 0 X)`, which overflows for the smallest fixnum: `(+ -2305843009213693952 0)` failed to compile with "integer
    overflow". The range is now tested without negating; eval-kl cases hold it.
  - Reviewed: `lower_prop` called each function by the symbol a variable held, which raised "not a function" on both
    sides, and took any two errors to agree, so none of its 1,220 comparisons compared a value. It calls through
    `function` now and compares the errors' text, a property fails where fewer than a quarter of its runs return a
    value, and a planted difference, each expression against itself plus 1, must fail and shrink to a leaf. Its NaN
    test, `(not (= X X))`, never held, as `=` is true for a NaN and itself: with real calls, `(fl+ A A)` failed on a
    NaN that both sides returned. Fixed, the ten checks pass, and still do at twenty times the trials. It runs in
    `test-typed`, which `test-core` holds, where the lowerer's changes are tested.
- **Rejected: exploring rewrites with an e-graph in `tools/check-opt.shen`.** `opt.explore` proved each rule an
  equality over unbounded integers, then saturated and extracted. A rewrite of the lowerer's must also raise where the
  code it replaces raises: it accepted `(- (+ x 4) 4)` to `x`, which `opt.rewrite-safe` refutes with fixnums in
  [-m, m-1], m = 1 and x = 0. Nothing called it, so it was removed.
  - Made sound, it would keep little. Rules that raise in exactly the states the terms they replace raise in, agree
    where both return and keep every variable keep each class's terms alike, so no analysis of classes is needed;
    but what passes is commutativity, `x + 0` and `x * 2` to `x + x`, which a person sees at once. Associativity,
    cancellation, `x * 0` to 0 and distribution, the rules that make saturation pay, all change where fixnum code
    raises.
  - What would make it useful: those rules guarded by a proof from `smt` that what they rewrite stays in range under
    the program's invariants, such as `0 <= start <= end < m`, and a cost drawn from the code the JIT makes, not a
    count of nodes. It would propose forms of typed loop arithmetic (offsets, `end - start`, an index times a width)
    that hoist or drop a check, the one kind of question `check-opt` has had, each so far a single rewrite a person
    found and `rewrite-safe` checked. Its cost is a query per match, which associativity and commutativity make by
    the thousand. Worth building when the typed optimiser rewrites loop arithmetic under invariants.

## Regular expressions (2026-12-05, Apple M3 Max)

- **Built:** `lib/regex/`, regular expressions over bytes in Shen alone. RE2-style strings, SRE lists and typed
  constructors compile to one IR, then a Thompson NFA; patterns with no assertion inside become a DFA of at most 512
  states over byte classes, run by typed loops over `shen-jit.bytes` tables, with `bytes.find` or `bytes.span` for
  a required first byte. Assertions, captures and patterns the DFA cannot hold run in a PikeVM. Measured when it was
  written, over 1 MB: a prefiltered `find` of `z[0-9]+` in 0.24 ms, `match?` of `[a-z0-9]+` in 1.39 ms (a loop
  written with `define-native` was said to take 0.77 ms) and `(a+)+b` in 2.09 ms.
  - **Rejected again: the DFA loops as native code** (2026-12-05, Apple M3 Max, against main 74876be1). The reason
    first given, that the library would need no native code, did not hold: `regex` requires `bytes`, which loads
    `native`. Written again, each a `for` over the input with checked reads of the class map, the transitions and
    the accepting states, over the same 1 MB, best of nine: the full match 1.53 ms against the typed loop's 1.39,
    and the leftmost-first find 1.17, with the test that returns to the prefilter, against 1.73. No program here
    searches with `regex` but its tests, so the third off a search does not pay for native code beside the
    typed loops.
- **What a review found, fixed the same day.**
  - `(?i)` added the other case to a class after `[^...]` inverted it, so `(?i)[^a]` matched "a" and `(?i)[^a-z]`
    matched every byte. The property tests' backtracking oracle folded the same way and agreed. Each part of a
    class takes both cases before `not` now, in the library and the oracle.
  - `[\D]`, `[\W_]`, `[^\S\n]` and the SRE `[set [not digit] "_"]` raised "invalid range bound not": a set read
    any two-element list as a range. The parser writes `[range Lo Hi]`, and a set's items are classes.
  - An escaped letter with no meaning was the letter: `a\Z` matched "aZ", and `\a`, RE2's bell, matched "a". It is
    an error now, and `\a` is byte 7.
  - `[[:digit:]]+` read as a set of the bytes of `[:digt` followed by `]+`, matching "d]]" and not "12". POSIX
    classes are read now, `[:^name:]` too.
  - A sequence that could never match was dropped with its groups: `(a)[^\x00-\xff]|(b)` gave "b" as group 1 of 2.
    It keeps its groups, and "b" is group 2 of 3, as in RE2 and Python.
  - The PikeVM used the prefilter only until a first thread started, then started one at every byte. `foo\b` over
    "f" and 1 MB of "a" took 41 ms, and 0.16 now. `find-all` over 1 MB of "foo bar baz qux " repeated, three runs
    each, the old library and the new in turn: `bar\B` 49 to 26 ms, `qux\b\d` 46 to 17.5, neither matching; `qux\b`,
    which matches at each candidate, 21 ms both, and `(?m)^foo`, where the assertion ends each attempt and the old
    code already jumped, 1.9 to 2.0 ms both.
- **Checked against Python's `re` over bytes:** random patterns nested up to 8 deep, over inputs up to 30 bytes,
  comparing `find-all` spans and every group of `captures`, some behind a prefix that overflows the DFA so that the
  PikeVM runs them. About 5,600 patterns before the fixes, leaving out the syntax they fix, and 2,600 after them,
  with that syntax, differed nowhere but in loops whose body can match empty, where a backtracking engine and Thompson's construction
  give different spans and groups; the oracle in `tests/regex_prop.shen` leaves those out too. A fourth property
  compares the PikeVM with its prefilter and without, and a planted jump one byte too far fails it and a unit case.
- **`find-all` in linear time** (2026-12-05, Apple M3 Max, against the library before, three runs of each in turn).
  Successive matches took time quadratic in the input: `find-all` of `(?:a.*z|a)` over 2 KB of "a" took 4 ms and
  over 8 KB 62 ms, as each search read to the end for a `z`, then the next started again one byte on. What follows
  a state at a position does not depend on the search that came to it, so where the DFA can read on past a match
  without matching again (some accepting state leads to one that does not), `find-all` keeps the states its
  searches had past their matches, a bit for each such state at each position, and a search that comes to a
  position in a state kept there stops. The PikeVM keeps the list of its threads' states, as once a search has a
  match it starts no thread. The memo grows to cover what a search reads more than 16 bytes past its match where
  an earlier one read past that match too, keeping what it held. `(?:a.*z|a)` over 8 KB of "a" 68 ms to 0.78, over
  32 KB 1,080 to 2.3; 32 KB of "a" and 63 "b" in turn 16.7 to 0.40; `(?:a.*z|b.*y|a|b)` over 16 KB of "ab" 270 to
  1.23; in the PikeVM, `(?:a.*z|a\B)` over 8 KB of "a" 2,690 to 5.6 and `(?:\ba.*z|a)` over 24 KB of "ab " 8,100
  to 9.9. Patterns that never read on past a match keep the loops they had: `qux`, `[a-z]+` and `b[a-z]*` over
  1 MB, timed alone, 4.08-4.18 to 4.08-4.10, 17.05-17.24 to 16.59-16.64 and 7.88-7.98 to 7.76-7.90 ms. Those that
  read on but never over another's bytes pay the memo's arguments and fields, about 10 ns a match:
  `(?:ERROR.*timeout|ERROR)` over 16,384 lines of 39 bytes 3.06-3.21 to 3.33-3.37 ms, and with `\b` after
  `timeout`, in the PikeVM, 58.7-60.0 to 63.2-63.4. A fifth property compares `find-all` with `find-from` a
  match at a time, over patterns that read on in two alternatives, with assertions at times, and in pairs and
  threes of bytes to a space and to a newline, so that the memo grows over what it holds; a planted bug in each
  of five places fails it: a state taken for another, in the DFA and in the PikeVM, a stop that drops the match,
  and what the memo keeps moved a position when it grows, in each.
  - **Rejected: the memo in the loops every search runs.** Ordinary `find-all`s took 15 to 24% longer, so a pattern
    that cannot read on past a match runs the loops it had.
  - **Rejected: one state for each position,** which was all `(?:a.*z|a)` needs. Two alternatives that read on in
    turn, `(?:a.*z|b.*y|a|b)` over "abab...", put the other's state there each time: 16 KB took 573 ms, against
    255 before, and a bit for each state ends that.
  - **Rejected: growing the memo wherever a search reads more than 16 bytes past its match.** Over lines where
    each match reads on to the end of its own, each match made a memo no search looked at: the 16,384 lines 3.2 to
    3.6 ms, and 3.4 now that it grows only where searches overlap. Taking the range test out of the loop gave 3.34,
    so what is left is in passing the memo, which a loop without it until an overlap would save at the cost of a
    third copy of the loop.
- **Left as it is.**
  - A DFA where more than 64 states can follow a match keeps no memo, as its bits would take more than 8 bytes a
    position, and `find-all` over it can still take time quadratic in the input. So can a loop over `find-from`,
    which shares nothing between its searches. The page says so.
  - The parser refuses `(?:^)*` and `(?i:$)?` ("cannot repeat anchor") and `a{` ("expected repeat count"), which
    RE2 accepts, reading a `{` that starts no count as itself. Errors, not wrong matches.
  - `\s` holds `\v`, as POSIX `space` does; RE2's does not. The page says so.

## Binary codecs (2026-12-05, Apple M3 Max, against loops written by hand)

- **Built:** `lib/codec`, `defcodec` over byte views. Fields are integers of either order, doubles and 64-bit words,
  constants, byte ranges, nested records, repeats and alternatives, with lengths, counts and tags that earlier fields
  give. Each codec gets a struct, `validate`, `parse`, `encoded-size`, `write!` and `encode`, and `validate-within`
  and `parse-within`, which take an end. They are `define-checked` under `(tc +)` where buffer's contracts bind: in a
  module that requires `buffer/contracts` itself, or in the REPL once that is loaded; elsewhere they are plain typed
  definitions.
  `buffer` gained `u16-le`, `u32-le`, `s32-be`, `s32-le` and `f64-le`, with their stores, contracts and ranges.
- **Measured:** 4 MB of 65,536 PNG chunks of 64 bytes, counted by a loop in a typed module, three runs of each mode in
  turn, in ns a chunk:
  - in a module that does not ask for `refine`: by hand 17.3 to 17.4, `validate` 18.4 to 18.6, `parse` 57.9 to 58.7,
    as it makes a struct and two slices;
  - under `refine`, whose calls test what they need as they run: by hand, `define-checked` with the same contract,
    24.8, `validate` 29.6, `parse` 69.7 to 69.8, as `validate` and `validate-within` each test their own;
  - under `refine` after `(refine.test -)`: by hand 17.4 to 17.5, `validate` 17.8 to 17.9, `parse` 57.4 to 57.8.

  Loading the thirteen codecs of `tests/codec_formats.shen` took 24 to 26 ms untyped, 37 to 42 typed and 55 typed and
  checked by `refine`. `make test-codec` takes 1.9 s.
- **A plain entry tests its range, and reads the view's length once.** Untested, `validate` at -1 of a codec that reads
  nothing, `(a : u8) (b : u8)`, gave 1. Testing the three conditions at each entry cost 3.5 ns a chunk, 18.0 to 21.4:
  the offset's sign alone cost nothing (17.9), sign and order 18.2 to 18.9. The rest was the view's length, read again
  by `validate-within` after `validate` read it to pass it on. Each entry now tests its range and calls a body, which
  the codec's own calls use, and `validate` and `parse` read the length once: 18.5.
- **Where it differs from the proposal, and why:**
  - `validate-within` and `parse-within`, with an end. A nested record, a repeat and an alternative must end within
    their parent, and a slice for each would allocate.
  - A nested record's end is tested again after `parse` and `write!` of it, two comparisons, as `refine` knows nothing
    of what a result holds and could not prove the parent's reads after it. A caller's loop over `parse-within` does
    the same.
  - A switch's alternatives are codecs, distinct, and the tag is said by the alternative where only the switch names
    it. A scalar would need a struct of its own to be in a union, and one codec for two values could not say which to
    write.
  - A switch's value becomes its alternative's by a private `codec.%cast`, `{A --> B}`, called only after a `where`
    guard tests the alternative. Rejected: a `verified` datatype rule from the union to its member. With its premises
    in one order it looped with the union's own rule ("maximum inferences exceeded"). Reordered, it held only under a
    `where`, as the kernel adds `P : verified` for a clause's guard and not for `if`, and a codec in two unions could
    loop again.
  - 64-bit words are two 32-bit reads in `codec`, not accessors in `buffer`, which nothing else needs yet.
  - Checked definitions only where buffer's contracts bind, not wherever `refine` is loaded. A contract binds the
    modules that ask for it, so a module that does not would get contracts it cannot see, and what a library's
    codecs became would depend on what was loaded before it. A checked codec names only checked ones, refused as it
    expands, as `refine` could prove nothing of what it calls of the others.
  - The module does not require `option`, which nothing in it uses.
  - A length may also mask or shift right by a constant, which `smt` decides. IPv4 keeps its header length in a
    nibble, where the proposal's example reads a whole byte.
  - A failed `write!` may leave the fields before the failure written; `encode` writes a view of its own. Testing all
    first would read every field twice.
  - Padding (`_`) is refused in this version, and `where` is only of scalars; a length or count has `(min N)` and
    `(max N)`. A repeat of a codec that can take no bytes needs `(max N)`, and a `repeat-bytes` records of a byte or
    more, which end it.
  - The round trip is checked as the bytes of a record parsed back encoding to the same bytes, since records hold views
    and doubles, which `=` does not compare by value.
- **Tested:** each kind of field read, refused and written, untyped, typed and checked; Shen/JIT's image header and
  trailer, read from the executable and encoded back to the same 120 bytes; typed loops over `validate`,
  `parse-within` and `write!` that `refine` proves, and seven that it refuses, as if `validate` gave -1, or for an end
  past the view; six refused calls of the new `buffer` accessors; 28 properties of 300 trials. Those are a round trip;
  `validate` and `parse` agreeing on records cut short, changed or after junk, about half of them whole, and on random
  bytes from every offset; and `write!` agreeing with `encode`. A planted `validate` that ignores its end fails two of
  them, shrunk to a view of one byte.
- **Reviewed the same day.** Of a review's findings, seven held, each reproduced first, and are fixed:
  - A length or count that was a constant below 0 was taken, and its test skipped: `(bytes -4)` gave `validate` 1, and
    a repeat of -1 a smallest size of -1. One that is below 0 whatever is read is now refused.
  - A formula could overflow on what it read: `(fx* n 1000000000000)` of a `u32-be` raised "integer overflow" in
    `validate` and `parse`. As it expands, generic arithmetic gives the least and greatest value of each step from what
    the kinds of its fields hold, and raises where one would not fit a fixnum, which refuses the declaration. Shifts
    are arithmetic and a mask gives from 0 to itself, so the ends bound what they give.
  - Numbers in a declaration were tested with `integer?`, true of a computed 5.0; `shen-jit.fixnum?` is not. Only a
    macro that computes a declaration can give one, as the reader reads 5.0 as 5.
  - A switch took values its tag cannot hold, as 300 of a `u8`.
  - In a namespace, a field named as a codec kept that codec's name from the namespace where `repeat`, `repeat-bytes`
    and `switch` named it, which then named no codec. A field's name is kept now only where a value stands.
  - A codec whose load failed, as a type error does, stayed known, and one that named it failed with an error of its
    own, `type error in rule 1 of p.user.encoded-size`, or an undefined function. A file is expanded whole before it
    loads, so a codec cannot become known only once it has loaded without refusing those after it in its file. Each
    expansion now begins by testing that the codecs it names have loaded, and ends by saying that it has.
  - Codecs were checked where the loading module asked for `refine` through any other, but buffer's contracts bind only
    a module that requires `buffer/contracts` itself. Without them a codec was proved against nothing, and an
    unguarded `(buffer.u8 V 100)` beside it was accepted. They are checked now where those contracts bind.

  Left: `encode` makes its view before `write!` tests the fields, so a record that fails to write costs one, as
  failing is the rare case. Doubles that are not finite, and -0.0, encode to the bytes they were parsed from, and now
  have a test. The 374 forms the test codecs expand to are as they were, apart from the new tests, and they loaded in
  22.9 to 23.4 ms untyped and 36.5 to 39.7 typed, against 23.6 to 25.9 and 37.2 to 43.6 before, five runs of each in
  turn. `make test-codec` takes 1.9 s.
