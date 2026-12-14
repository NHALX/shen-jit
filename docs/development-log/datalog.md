# Datalog storage, evaluation and queries

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## The first version (2026-11-07, Apple M3 Max, against SWI-Prolog 10.0.2)

`lib/datalog.shen`, about 900 lines of code with its plain evaluator, needing no other library. Chosen as the first application library because it depends on nothing else and has
independent oracles.

- **Shen forms, no textual syntax.** Variables are already Shen's, and a program stays data. Soufflé's notation would have
  needed a parser for no gain yet.
- **Generated KL only, no plan interpreter.** Two execution paths would be more code, and compiling is cheap: for the program behind the kernel call
  graph, 20 functions, 0.008 ms to check and plan and 0.11 ms to generate and install, each over 500 rounds, and its first run takes 0.36 ms more than the next, which is the JIT.
  So a one-shot query pays nothing to speak of, and no interpreter was built to compare.
- **Functions, not closures, for loops.** Each atom's loop is a named function, a self tail call taking what it passes on as parameters. They are named per
  program and layout, so they are bounded and show in a backtrace. Closures were not measured.
- **Packed tuples, kept.** Against vectors, in ms, packed then vector: closure over 3000 random edges (1,388,324 tuples) 287 to 348, 386 to 642;
  dense closure 14, 21.5; nonlinear closure 785, 1465; same generation 26, 40; a skewed join (2,222,705 tuples) 329, 560; the call graph 18, 24. A vector must
  stay for wide relations, so both exist; the cost is a form for each of tuples, columns and keys. Rounding the bits to 12, 20 or 30 lets shifts and masks be immediates
  and bounds the layouts a program meets to four.
- **Retained tuples did not call for a byte-buffer engine.** 177 MB resident at 1,388,324 tuples, with one index. Not needed for anything measured.
- **Not tried:** telling new from old tuples in the atoms around the one read as new. Nonlinear closure makes 41,142,395 derivations for 88,803 tuples, which is where it would help,
  and is the slowest row even so.
- **The bug tests found:** a relation could appear several times in its component, and merging it again wiped its new tuples, losing results. All layouts agreed and the fixtures
  by hand passed; only generated programs against the reference showed it, in about 3% of them.
- **Does it notice?** 13 planted bugs, one at a time, each failed `make test-datalog`, from a missing second round to a dropped filter. It takes 0.23 s, and 62 s under `SHEN_JIT_GC_STRESS=1000`, which passes.
- **Against an engine sharing nothing:** SWI-Prolog's tabling agrees on 300 generated programs (3,787 tuples), and on the larger workloads. Soufflé was not available.
- **Its speed, as a reference.** Evaluation alone, with the same programs and facts, in ms, ours then SWI-Prolog's: skewed join (2,230,489 tuples) 357, 517; mutual recursion (3,032) 0.8, 1.8; sparse closure (1,391,323) 280, 1,002;
  dense closure (90,292) 16, 84; nonlinear closure (90,292) 806, 7,695; same generation (52,332) 28, 262; triangles (1,506) 0.4, 13.6; the call graph (132,214) 20, 701. Ours is `datalog.run` and reading every tuple back, best of 3, by wall clock, with interning the facts included.
  Theirs is every table and every answer enumerated with printing removed, the middle of 3 fresh processes, by CPU time, leaving out 14 to 44 ms of startup and loading. Not like for like: tabling is a general mechanism working top-down inside a full Prolog, the rules ran as written
  there while ours reorders joins, and hand-ordered Prolog was not tried. The call graph's gap may come from one table for each bound first argument, which was not measured. The rows closest together spend their time hashing and allocating tuples.
- **The call graph:** 731 functions and 4,730 calls from the kernel's KL give 125,617 pairs reached in 48 rounds, in 18 ms.

## Choosing join order while running (2026-11-07, Apple M3 Max, against the fixed plans before)

The idea is Carac's (Adaptive Recursive Query Optimization, ICDE 2024): sizes change round by round in a recursive query, so no fixed order stays right, and regenerating code during a run costs little here, at 0.11 ms a program. It needs rules with many atoms, as a transitive closure has nothing to reorder. Tried on Andersen's points-to analysis over generated statements, with the rules' atoms in two orders.

| ms, order a / order b | Small: 75,267 `vpt` | Large: 177,585 `vpt`, 681,172 `hpt` |
| --- | --- | --- |
| Fixed, most columns known next | 853 / 334 | 12,448 / 1,438 |
| Sizes, planned once at the start | 849 / 1,070 | 12,278 / 14,776 |
| Sizes, planned again when one doubles | 281 / 340 | 1,218 / 1,606 |

- **Kept.** Re-planning takes a written order that costs 2.6 to 8.7 times as much down to about what the better one costs: on the large row 15% faster than the better fixed order on one row and 12% slower on the other. Planning once from the sizes at the start does not help, since most tuples do not exist yet: it is what happens as the relations grow that matters.
- **The written orders were a surprise:** the one first written as the good order, by hand, was the bad one, 2.6 and 8.7 times worse. That is the case for not asking.
- **Nothing lost elsewhere.** Closures, same generation, the call graph and the skewed join are within about 5% of before. Mutual recursion makes 15 plans, one each round, in under a millisecond.
- **Rejected:** counting an index not yet built as dearer, which favours indexes already there, took the large row from 136 ms to 275 and 1,460 ms at factors 2 and 4 on an earlier form of this workload. Re-planning only on a factor of 4 or 8 instead of 2 did no better, from 135 to 158 and 179 ms.
- **What is left:** indexes stay once started, so a plan change can leave one maintained and unused. The tuple counts show what storage work remains: 13,391,521 derivations for 177,585 `vpt` tuples.
- **Checked** against a separate evaluator in Python, written from the analysis's definition, on the large row in both orders, and against the reference on 300 generated programs under both kinds of plan. SWI-Prolog's tabling ran out of its default table space on this analysis after 75 s, in order b; a larger space was not tried.

## Flat storage (2026-11-07, Apple M3 Max, against the dictionaries and lists before)

A profile of the first version put 60 to 64% of the time in `sj_dict_put`, 13 to 17% in the insert path around it, 10 to 13% in the collector copying tuples, and 1 to 3% in the generated joins, so that a better code generator could have gained almost nothing. A prototype first: deduplicating in a flat table written as a native kernel cost 10 to 32 ns per derivation, the loop aside, against 17 to 159 ns for the dictionary, with the table sized in advance.

Now a tuple is u32 columns in a byte buffer, new tuples are a range of it, and tables are open addressed with their hash's top half in each entry. Packing tuples into one integer, kept above, is gone with its layouts: every arity is the same code, and a column is read straight from the buffer. Generated kernels need `lib/native.shen`, which adds about 31 ms to a program's load.

| ms | Before | Flat |
| --- | --- | --- |
| Closure, sparse (1,388,324 tuples) | 277 to 333 | 154 to 177 |
| Closure, dense (88,803) | 15.5 | 9.4 |
| Nonlinear closure (88,803) | 820 to 858 | 483 to 491 |
| Same generation (46,678) | 27 | 20.5 |
| Skewed join (2,222,705) | 331 to 566 | 131 to 134 |
| The kernel's call graph (125,617) | 20 | 10 |
| Points-to, small, orders a and b | 281, 340 | 192, 219 |
| Points-to, large, orders a and b | 1,218, 1,606 | 742, 807 |
| Mutual recursion (15), triangles (17) | 0.7, 0.4 | 0.8, 0.4 |

- **The collector has nothing left to do:** 0.3% of CPU on the closure against 7 to 13%. 140 MB resident at 1,388,324 tuples against 177 MB. This reverses the note above that retained tuples did not call for a byte-buffer engine: true if fast enough is the goal.
- **Where the time goes now:** on the closure and the join, the insert kernel 50 to 55% and rehashing 13 to 25%, with allocating and zeroing buffers about 10%. On points-to, insert 50%, find 14%, the generated loops about 20%.
- **Fingerprints hide bugs from small tests.** Values in a run are small and dense, and a multiplicative hash spreads them without collisions, so a kernel that trusted its fingerprint passed everything. It takes 300,000 random tuples, over the kernels directly, and an index on a column of full 32-bit values. Three planted bugs of that kind are what showed this; with those tests, each is caught, as are 8 others planted in growth, chains, merging and starting indexes. A ninth other, a scan reading what its round adds, changes no result, as derivations are monotonic.
- **Not tried:** sorted arrays merged each round, in place of the tables; Free Join; keeping the two columns of a small tuple in the table entry, which would avoid reading the buffer on a repeat; native join loops; growing tables by more than double, which would trade memory for rehashing.
- **Checked** against SWI-Prolog on 300 generated programs and on three larger workloads (51,834 to 132,214 tuples), against the Python evaluator on points-to, and under `SHEN_JIT_GC_STRESS=1000` in 57 s without the kernel test, whose allocation is too much there.

## Kernels with structured control (2026-11-07, Apple M3 Max, against the same kernels with labels)

Insert, find, index and rehash are written with `while`, `for`, `when`, `unless`, `exit` and `and`, from `lib/native.shen`, in place of labels and jumps: 65 lines where there were 99, and no label left. Five runs each, in alternation: closure 115 to 124 ms against 123 to 131, the skewed join 121 to 126 against 120 to 128, small points-to 160 to 163 against 158 to 164, within noise. Fingerprint bugs planted in the structured kernels are caught as before.

## Native joins (2026-11-07, Apple M3 Max, against the same joins as KL)

The first real use of `lib/native.shen`'s structured control from a generator rather than by hand. Each join order is one kernel: a `for` for a scan, a probe and a `while` along the chain for a lookup, the head's insert inline, and a KL function around it that grows the head relation when the kernel says it is full and calls it again. 206 lines of code, beside the KL generator, which stays for what does not fit.

| ms, two runs each, later runs | KL joins | Native |
| --- | --- | --- |
| Closure, sparse (1,388,324 tuples) | 117 to 122 | 82 to 101 |
| Closure, dense | 9.0 to 9.3 | 5.9 to 6.8 |
| Nonlinear closure | 464 to 467 | 207 to 230 |
| Same generation | 19.2 to 19.7 | 11.8 to 12.6 |
| Skewed join (2,222,705) | 121 to 124 | 88 to 100 |
| The kernel's call graph | 9.7 to 10 | 7.3 to 8.1 |
| Mutual recursion, triangles | 0.7, 0.3 | 0.7 to 1.1, 0.3 |
| Points-to small, orders a / b | 177 / 264 | 115 / 171 |
| Points-to large, orders a / b / c | 780 / 1,027 / 1,032 | 506 to 536 / 717 to 720 / 670 to 728 |
| Chain of four joins, orders a / b | 17.4 / 17.4 | 16.7 to 18.4 / 16.9 to 18.4 |

- **Kept.** 1.2 to 2.2 times as fast where joins do the work, and the same where loading facts does. Nonlinear closure gains most, as it is 41 million derivations of which almost all are repeats, each now a probe without a call.
- **Compiling costs more:** a four-rule program run over three facts, compiling every plan each time, took 0.90 ms against 0.25 with KL joins, 200 runs each. A run that makes 46 to 66 plans, points-to, shows no difference in its first run.
- **A variable costs no register,** being read from its column at each use, and nothing showed a cost in that: a column read is one load from a buffer the kernel holds.
- **Restarting.** A kernel cannot call to grow a relation, so it returns where its outermost scan stood, plus one. A first version resumed an inner scan's position when the plan began with a lookup, and so skipped tuples: 1 generated program in 300 found it. Only a scan at the first level resumes now; anything else starts again from the beginning, which repeats derivations and nothing else.
- **Register limits.** Every name is a register, live for the whole kernel, and 16 word registers is the most: a four-atom chain needed 17 and fell back to KL, until the insert's offset temporary went, recomputed instead. Temporaries used only within one step share names across steps, which the generator must know is safe. With that, no plan in the tests or workloads falls back; a wider one would, correctly, and `datalog.*fallbacks*` counts them.
- **What the structured forms did well:** a step's statements nest inside the previous step's loop, so the generator is a fold over the plan with no label bookkeeping; named loops let a probe or an insert exit itself inside any depth; the expander drops joins that cannot be reached, so the checker's refusal of unreachable code never came up.
- **What they lacked:** reuse of registers by liveness, the one limit hit. An empty `and` is true, which let a scan with no checks generate a needless `when` until the generator left it out. Neither called for a change to `lib/native.shen` yet.
- **Checked** against the reference and against the same programs with KL joins on 300 generated programs, against SWI-Prolog on 300, and on a plan that begins with a lookup and grows its head partway through an inner scan. Results on every workload match the KL joins' tuple counts.

## Stratified negation (2026-11-07, Apple M3 Max)

`(not (edge X _))`, with every variable in it bound by a positive atom. A relation cannot depend on the negation of one that depends on it, which the checker refuses, naming the rule; so what is negated is in an earlier component and complete when read.

- **No new machinery for order:** a negated relation is a dependency like any other, so the components already put it first. A negated atom is a condition like a comparison, placed as soon as its variables are bound, and a probe of the relation's table, of an index for some columns, or of its size for none. The probe loop that lookups had became one function that member, chain and negation share.
- **The reference stays apart:** it numbers strata from the rules, by a fixed point of its own, and runs each in turn, where the engine uses its components.
- **Generated programs** sometimes add a negated atom of bound variables, constants and `_`, and drop negations from the last rules until the program is stratified: 59 of 300 keep one, all with two strata or more. They agree with the reference, with KL joins and with SWI-Prolog, which reads it as `\+` since the relation is complete.
- **Planted bugs:** a negation that ignores a match fails 13 checks, and an empty test inverted fails 4. Dropping one key's equality from the probe passes everything, as no fingerprints collide among small interned ids: the blind spot noted for the table kernels, which a test with full 32-bit values would close.
- **Nothing lost:** the workloads, which have no negation, are within noise of before.

## Arithmetic, and integers as themselves (2026-11-07, Apple M3 Max, against the negation commit)

`(+ A B)`, `(- A B)` and `(* A B)` on either side of a comparison, and `(= D (+ D0 W))` binding `D` when nothing else has. A binding is a condition that becomes ready once what it reads is bound, and may make others ready, so the planner looks again until nothing more is; atoms after it can look the variable up. Division was left out, as a kernel would have to check for zero, and nothing asked for it.

- **Integers stopped being interned.** Arithmetic makes values no table holds, and a kernel cannot intern. An integer column now holds its own 32 bits, as Soufflé's does, and only symbols and strings are interned. This removed the table of integers that native comparisons read, and limits integers to 32 bits, signed, which the checker enforces on facts and constants.
- **Overflow raises everywhere alike.** Each operation is checked to be 32 bits, by the reference too, so that a 64-bit intermediate can never wrap unseen. In a kernel each result goes to a word register, the second operand of each in the register after the first's, so a few registers serve any depth; outside 32 bits, it returns a code above any place to start again from, and the KL around it raises. Which of a rule's conditions runs first is the planner's choice, so a rule whose filter would have failed may still raise.
- **Fingerprints, again.** With full 32-bit values, a test of 150,000 random tuples, most keys absent, compares native joins with KL joins on lookups, members and negations. Dropping the key check is now caught in each probe: 11, 14 and 6 wrong tuples. It needs keys of two columns: for one, the fingerprint of a 32-bit value almost determines it, so no collision showed and the check matters little there.
- **Generated programs** sometimes bind `K` to arithmetic on what the body binds, kept between -4 and 4 so that recursion ends, and sometimes compare an expression: of 300, 131 bind and 64 compare. They agree with the reference, KL joins and SWI-Prolog, which reads a binding as `is`.
- **Speed:** facts load faster, with no integers to intern: the four-join chain 12.3 ms against 17, mutual recursion 0.4 against 0.7. Points-to, three alternating pairs on a loaded machine, 546, 544, 579 ms before against 533, 620, 614 after on the large row, which is within the noise there. The other workloads are within noise.
- **The suite** takes 1.5 s with the larger test.

## Aggregates (2026-11-07, Apple M3 Max, against the arithmetic commit)

`(= N (count (edge X _)))`, `(sum W Atom)`, `(min W Atom)` and `(max W Atom)`. The keys are the atom's variables that appear elsewhere in the body, decided by the checker from the rule as written, so that no plan can change what is grouped. Over no tuples, count and sum give 0, and min and max give nothing, so the rule does not hold: Soufflé's choice, and SWI-Prolog's `aggregate_all`.

- **The same shape as negation:** the relation aggregated must be complete, so it is a dependency in an earlier stratum, refused in a cycle. An aggregate is then `=` with a fold for its right side: it binds its variable once its keys are bound, or compares when that is bound already.
- **Native, no fallback:** a kernel folds into a register of its own, over a loop for no keys, a probe of the relation's table for a whole tuple, and an index's probe and chain for some columns; the probe loop is the one lookups and negation share. min and max start just outside 32 bits, where nothing leaves them. A sum is checked once, at the end, as a check of each partial sum would raise or not by the order of the tuples. Six aggregate rules of the tests compile to six kernels.
- **Grouping by free variables was left out:** Soufflé's and SWI-Prolog's `aggregate_all` count every match of the atom, which a relation of sets makes each tuple once; grouping is by what the rest of the body binds.
- **Generated programs** sometimes add an aggregate with keys, constants, `_` and variables of its own, which may repeat; a rule with one is dropped whole when the program would not be stratified. Of 300, 44 keep one, 5 of them comparing. They agree with the reference, KL joins and SWI-Prolog. Planted, a min that keeps the larger fails 5 checks and a chain that skips its update 19.
- **Nothing lost:** the workloads, with no aggregates, are within noise of before.

## An analysis of the kernel's call graph (2026-11-07, Apple M3 Max)

A workload that uses what the last three entries added, on the same 731 functions and 4,730 calls as the call graph: what is dead (negation), what calls nothing and what is called but never defined (negation with `_`), fan-in and fan-out (count), the hubs with 20 callers or more, each function's call depth from a root bounded at 12 (arithmetic), and the shallowest (min). Eleven rules, 27 rounds, 25 plans.

- **Agreed** with the reference on the whole graph, in 1.3 s, with KL joins, and with a version written by hand for SWI-Prolog, on all 4,332 tuples of its nine relations.
- **Its time is loading:** 1.9 ms a run, of which 1.3 ms is interning and storing the facts, which a program with no rules takes alone; the rules take about 0.6 ms. KL joins take 1.9 to 2.0 ms, so native kernels gain little here, where the relations are small. Its first run takes 4.3 ms against 2.9 with KL, which is compiling 25 kernels.
- **So what would help such an analysis** is loading, not joins: interning symbols through a dictionary, one fact at a time. Not tried.
- **Under GC stress,** with negation, arithmetic, aggregates and native joins, `make test-datalog` passes all 3,943 checks under `SHEN_JIT_GC_STRESS=1000` in about six minutes, with the fingerprint test cut to 3,000 tuples. At 150,000 it did not finish in 15 minutes: each collection copies the facts it holds.

## Against Soufflé (2026-11-07, Apple M3 Max, Soufflé 2.5 from Homebrew)

The same rules and facts, written out for Soufflé; every result it finished matches ours. Its compiled programs are built from the C++ it generates with the flags of its own compile script, as that script's include paths fail in Homebrew's bottle. That bottle has no OpenMP, so Soufflé ran on one thread, as we do, and it keeps 64-bit values where we keep 32. Times in ms, best of three: ours is `datalog.run` with facts as a list, and Soufflé's its process less the same with no facts, which is its startup, about 15 ms. Building took it 3.0 to 3.7 s a program.

| ms | Ours | Soufflé compiled | Soufflé interpreted |
| --- | --- | --- | --- |
| Closure, sparse (1,388,324 tuples) | 129 | 429 | 551 |
| Closure, dense | 9.6 | 36 | 49 |
| Nonlinear closure | 501 | 673 | 1,373 |
| Same generation | 21 | 53 | 77 |
| Mutual recursion | 0.8 | 0.2 | 1.1 |
| Triangles | 0.3 | 0.1 | 0.3 |
| Skewed join (2,222,705) | 160 | 104 | 192 |
| The kernel's call graph | 11 | 44 | 57 |
| Points-to small, order a / b / c | 191 / 215 / 189 | 1,394 / over 100 s / 211 | 2,945 / over 100 s / 363 |
| Points-to large, order a / b / c | 704 / 804 / 665 | 16,525 / over 100 s / 860 | 35,200 / over 100 s / 1,403 |

- **Soufflé joins in the order written,** and orders a and b, made up for testing our planner, are bad for it. Order c is how points-to analyses are written. Its profile-guided schedule, statistics taken on the small case and applied to the large one, gave about 1,090 ms from order a and from order c, against 860 for order c as written.
- **So on one thread:** ours is ahead on the closures, same generation, the call graph and points-to, 1.3 times Soufflé's best schedule there, and behind on the skewed join, at 1.5 times its time, and on runs under a millisecond.
- **In parallel,** with Soufflé 2.5 built from its release source with OpenMP from Homebrew's libomp and 32-bit values, as ours. Its parallel code is generated only when `-j` is given then, so programs are generated with `-j auto` and run with each count. Compiled, its startup taken away, ms, on a machine whose load was 3 to 4 from other work:

  | ms | Ours | 1 thread | 4 | 8 | 12 |
  | --- | --- | --- | --- | --- | --- |
  | Closure, sparse | 125 | 389 | 170 | 159 | 157 |
  | Closure, dense | 10.6 | 34.5 | 13.6 | 11.2 | 10.6 |
  | Nonlinear closure | 514 | 585 | 163 | 87 | 62 |
  | Same generation | 21.6 | 47.4 | 15.9 | 11.2 | 9.2 |
  | Skewed join | 132 | 102 | 26.7 | 19.7 | 16.6 |
  | The call graph | 11.9 | 42.9 | 23.4 | 29.9 | 29.2 |
  | Points-to small, order c | 193 | 197 | 63.6 | 45.4 | 40.5 |
  | Points-to large, order a | 691 | 15,238 | 4,045 | 2,126 | 1,491 |
  | Points-to large, order c | 685 | 770 | 257 | 193 | 168 |

  On 12 threads it is 2.3 to 8.3 times our time on nonlinear closure, same generation, the skewed join and points-to as written, about even on the dense closure, and behind us on the sparse closure, the call graph, whose recursion goes deep and narrow, and a badly ordered rule. Its build with 32-bit values is also a little faster on one thread than the bottle's with 64. One thread runs Shen at a time here, so this is the gap that stays.
- **Not measured:** its magic sets.

## Loading facts (2026-11-07, Apple M3 Max, against the commit before)

The call-graph analysis spent 1.3 of its 1.9 ms loading 5,463 facts, and timing the parts showed interning was not most of it. Each fact looked its adder up by a name built from its arity and interned, 482 µs in all; its relation's slot by position in a list, 120 µs; and checked itself apart from encoding, 112 µs. Interning and encoding took about 420 µs.

- **Done:** a dictionary per run gives each relation's record, types and adder, and values are checked as they are encoded, with `datalog.check-fact` called only to say what is wrong. Loading takes 736 µs against 1,310.
- **Measured:** the analysis 1.1 to 1.2 ms against 1.8, and the four-join chain, 60,000 facts, 5.9 to 6.0 ms against 12.3. Points-to is joins, and did not move.
- **Left:** interning, about 40 ns a value through `shen.dict`. A table of its own would take more code than this is worth now.

## Adding facts (2026-11-07, Apple M3 Max, against full runs)

`datalog.add` gives what a run of every fact would, going on from the database it is given, which it changes. Each relation's size before the facts is its mark. A component that reads only relations that grew goes on semi-naively, with one variant of each rule for each atom of such a relation, reading what is past its mark; one that negates or aggregates a relation that changed, or reads one that was evaluated again, is emptied to its facts and evaluated again; the rest stay. The database keeps every fact for this.

| ms, best of five | Full run | Adding 10 | Adding 1 |
| --- | --- | --- | --- |
| Closure, sparse (1,388,324 tuples) | 82 to 84 | 5.0 | 4.0 |
| The kernel's call graph | 7.0 | 1.7 | |
| The kernel analysis | 1.06 | 0.30 | 0.17 |

- **The first add can build an index** the full run never needed: the closure's new edges look `path` up by its second column. A second add of 1 to the same database took 2.4 ms and of 10 1.9 ms, with new paths derived over 33 more rounds.
- **Not done:** removing facts, which would need counting or deleting and rederiving; a new run does it. Recomputing only the part of a component that a change reaches.
- **Checked:** every fixture and generated program also runs with its facts in three parts, a run and two adds, against the reference: 4,943 checks. Planted, a delta of only the last round fails 89, a negated change treated as growth 20, facts not given back to a component evaluated again 102, and growth not passed on 4. A sum that passes 32 bits on the way between adds raises then, as the database it would be does.

## Removing facts (2026-11-07, Apple M3 Max, against full runs)

`datalog.remove` takes facts out of those the database keeps and evaluates again, in order, each component that holds a relation that lost one or reads one evaluated again. Storage never deletes. This was chosen over deleting and rederiving, which would be faster for a small removal from a large recursive relation but needs storage that can delete: tombstones, with a check of each tuple in every native scan and probe even for programs that never remove, or compacting each relation after a removal. Neither is built; compacting would keep the kernels as they are.

| ms, best of five | Full run of what is left | Removing 10 | Removing 1 |
| --- | --- | --- | --- |
| Closure, sparse (1,361,567 tuples left) | 88 | 84 | |
| The kernel's call graph | 6.0 | 6.6 | |
| The kernel analysis | 1.09 | 1.49 | 0.66 |

- **About a full run of what it reaches:** a removal from a relation everything reads costs a run, and up to 1.4 times one on the small analysis, where finding the facts that go, about 250 µs with a dictionary keyed by fact, and loading each component's facts again show. A removal that reaches less costs less.
- **Checked:** every fixture and generated program also removes its middle third and adds it back, against the whole result, and every generated program compares the removal alone with the reference over the facts left: 6,839 checks. Planted, readers not evaluated again fail 10, removed facts given back 609, and no relation counted as losing one 609.

## Against Soufflé again, with native joins (2026-11-07, Apple M3 Max, the same builds of Soufflé 2.5)

The same comparison after native joins and arithmetic, the same builds and settings, so that only our side changed; load 2 to 2.4, and 6 by the end of the parallel run. Every result Soufflé finished matches ours. Ms, best of three.

| ms | Ours | Ours before | Soufflé compiled | Soufflé interpreted |
| --- | --- | --- | --- | --- |
| Closure, sparse (1,388,324 tuples) | 99 | 129 | 429 | 562 |
| Closure, dense | 6.2 | 9.6 | 37.5 | 50 |
| Nonlinear closure | 239 | 501 | 673 | 1,376 |
| Same generation | 11.7 | 21 | 54 | 76 |
| Mutual recursion | 0.5 | 0.8 | 0.2 | 0.3 |
| Triangles | 0.2 | 0.3 | 0.0 | below its startup |
| Skewed join (2,222,705) | 110 | 160 | 103 | 189 |
| The kernel's call graph | 8.3 | 11 | 44 | 56 |
| Points-to small, order a / b / c | 131 / 155 / 136 | 191 / 215 / 189 | 1,398 / over 100 s / 224 | 2,956 / over 100 s / 370 |
| Points-to large, order a / b / c | 475 / 545 / 449 | 704 / 804 / 665 | 16,512 / over 100 s / 946 | 35,618 / over 100 s / 1,487 |

- **On one thread** we are now ahead everywhere but the skewed join, at 1.07 times Soufflé's time where it was 1.5, and the runs under a millisecond. Points-to as analyses write it, order c, is 2.1 times as fast as Soufflé's compiled program.

In parallel, the OpenMP build with 32-bit values:

| ms | Ours | 1 thread | 4 | 8 | 12 |
| --- | --- | --- | --- | --- | --- |
| Closure, sparse | 95 | 403 | 179 | 161 | 156 |
| Closure, dense | 6.3 | 36.5 | 13.1 | 11.2 | 10.3 |
| Nonlinear closure | 243 | 601 | 162 | 86 | 64 |
| Same generation | 11.7 | 48.1 | 15.2 | 11.1 | 9.3 |
| Skewed join | 103 | 100 | 26.7 | 16.5 | 15.6 |
| The call graph | 8.4 | 40.7 | 24.6 | 29.9 | 30.8 |
| Points-to small, order c | 132 | 195 | 65.4 | 45.8 | 40.5 |
| Points-to large, order a | 493 | 15,355 | 4,054 | 2,132 | 1,494 |
| Points-to large, order c | 536 | 792 | 260 | 192 | 165 |

- **On 12 threads** Soufflé is now 1.3 times our time on same generation, 3.3 on points-to as written, 3.8 on nonlinear closure and 6.6 on the skewed join, against 2.3 to 8.3 before. We are ahead on both closures now, the dense one included, on the call graph and on the badly ordered rule. Our points-to large, order c, read 536 ms here and 449 on the one-thread run, as the load rose during this one.
- **What is left is threads:** at one thread each, only the skewed join is behind, and the gap on 12 is what Soufflé's parallel joins give it.

## Old tuples in the other atoms of a rule (2026-11-08, Apple M3 Max, against the commit before)

A rule with several atoms of its own component had a variant for each, reading that atom's new tuples and all tuples of the others, so a combination of tuples that were new together was derived once for each of them. Nonlinear closure, `(path X Z) <-- (path X Y) (path Y Z)`, made 41,142,495 derivations for 88,803 tuples and was the slowest row. Now the variant of the first atom to read a new tuple derives such a combination, and the component's atoms before it read only the old tuples, from before the round's new ones: a scan stops where the new tuples begin, a walk along an index's chain skips them, which is cheap as a chain runs from the newest, and a probe of the table ignores them. About 30 lines of code more.

| ms | Before | After | Derivations before, after |
| --- | --- | --- | --- |
| Nonlinear closure (88,803 tuples) | 221 to 228 | 154 to 157 | 41,142,495, 26,376,080 |
| Points-to small, order a / b | 129 to 131 / 152 to 155 | 107 to 111 / 139 to 145 | `vpt` 5,427,412 / 5,381,929, 3,731,744 / 4,499,143 |
| Points-to large, order a / b / c | 519 to 533 / 634 to 636 / 499 to 521 | 468 to 478 / 600 to 613 / 471 to 475 | `vpt` 15,152,158 / 15,073,805, 11,433,013 / 13,072,769 |

Nonlinear closure is `make bench-datalog`'s later runs; points-to is three runs of each, alternating, at a load of 2.8.

- **Kept.** Nonlinear closure now makes exactly its edges plus, for each node, the paths into it times the paths out of it: each combination once. Against Soufflé's compiled program on one thread, the same build as before: 142 ms against 671, where it was 239 against 673, and points-to large in order c 415 against 916. Points-to gains 5 to 17%, least in order b, which keeps more derivations. Workloads with one recursive atom per rule are as before, as nothing changes for them.
- **The first round halves too:** it reads every tuple as new, so every variant but the first used to make the whole join again; the atoms before now read nothing there.
- **Rejected: estimating an old atom by its old tuples alone,** in the planner. The same derivations on every row and times within the noise, alternating three times, and points-to started one more index.
- **Tests had to count derivations.** Reading too much changes no result, only repeats work: of 7 bugs planted that way, none failed a check, and of 3 that read too little, all did (39 and 11 checks, and a crash). Three programs now check derivation counts, a lookup's chain, a scan and a probe each, with KL joins within one per growth of the exact count and native kernels within what starting again after growing repeats; each of the 7 fails one. Checked against the reference, KL joins, adds and removals on 300 generated programs, and SWI-Prolog's tabling on 300.

## Records and types of several constructors (2026-11-08, Apple M3 Max, against the commit before and Soufflé 2.5)

Soufflé has records and algebraic data types. Here a type is `(type shape [circle point integer] [rect point point] [blank])`, a value a list headed by its constructor, `[rect [pt 1 2] [pt 4 6]]`, and in a rule, brackets are a record, taken apart in a body atom and made in a head or by `=`. About 290 lines of code, of 2,270.

- **Decided: a record is interned, in a table of its type's.** The table is a relation like any other, of u32 columns: the constructor's number and the fields, as many as the widest constructor has, the rest 0. A column of the type holds the record's position there. So tuples stay packed u32 of one stride, an index or a probe needs nothing new, equal records are equal words, and code that uses no records is the same as before. Soufflé interns records too.
- **Rejected before building: records inline,** their fields flattened into the tuple's columns. A fixed width per type allows no recursive type, and a variable width breaks the one stride a relation's kernels assume. **Rejected: Shen values as opaque interned values,** through the dictionary that interns symbols: a kernel cannot intern, so a rule could neither make nor take one apart. **Not tried: taking records apart by a join** with the type's table, keyed by position, which would reuse the planner, but probes an index for each record where a load reads its field.
- **Taking apart reads, making interns.** A body atom reads a field from the record's position, one load, after checking its tag when the type has more than one constructor: a field of another constructor may be an integer, and read as a position it would be outside the table. So a kernel's checks are in column order and short-circuit, and KL takes records apart with a `let` only after the `if` of its tag. A head, `=` or a lookup's key whose variables are all bound makes the record as a head adds a tuple, inline, found or added; with no room it returns to grow, now every table the kernel adds to. A lookup of a record never made adds it, as Soufflé's does: wasted room, never a wrong answer. A negated record cannot hold `_`, as a negation probes by its keys and does not match the rest; that limit kept it small.
- **Speed,** routes as lists along a random graph, 3,000 nodes, 12,000 edges and 100 starts, bounded at 7, giving 536,345 records in `route` and 11,787 tuples of `second`, which takes two apart: 54 to 64 ms, 131 to 138 with KL joins, against 290 to 320 ms for Soufflé's compiled program, its whole process, which agrees on both counts. Every record rule in the tests and that workload compiles to a native kernel.
- **Nothing lost:** the workloads, which have no records, are within noise, three alternating runs. Loading facts, which now dispatches records too, took 4 to 9% longer at first, from passing a failure value back through each column and then from a sixth argument; written as before, with the record clause guarded by `cons?`, it is within about 2%, at 4.11 against 4.04 ms for 60,000 integer facts and 7.44 against 7.31 for symbols, best of four at a load near 3.
- **Tests:** fixtures by hand, and generated programs: every one now has a type of two constructors whose fields are not records, so that its values are finitely many, and of 300, 185 have a column of it, 150 records in rules and 123 records made in heads. They agree with the reference, KL joins, adds and removals, and with SWI-Prolog's tabling, which reads records as compound terms, on all 300. Planted, a missing tag check fails 31 checks natively and 8 in KL, a field read one off 30, a found record's position plus one 16, a wrong tag when loading 36, records read from the tag's column 16, a KL position plus one raises, and tables of made records left ungrown hang. Counting an unpack's bindings as what it uses changes nothing, as KL binds them again.

## Queries by demand (2026-11-08, Apple M3 Max, against whole runs and Soufflé 2.5's magic sets)

`(datalog.query Name Facts (depends a X))` gives what `datalog.ask` would of a run, deriving only what bears on its constants, by magic sets. The program is rewritten for the query's adornment, which columns a constant binds, once, and kept with it; a relation reached positively gets a copy per adornment, guarded by a magic relation of the values asked for, and the magic relations pass bindings along each rule in the order the planner would choose with no sizes. About 130 lines of code.

| ms | Query, first | Query, later | Run and ask |
| --- | --- | --- | --- |
| Closure, sparse: `(path 1774 X)`, 1,174 answers | 1.5 to 3.5 | 0.3 | 115 to 117 |
| Closure, sparse: `(path X 7)`, 1,207 answers | 75 to 82 | 74 to 75 | 116 |
| Call graph: `(reaches X =)`, 626 answers | 1.8 to 2.0 | 0.9 | 11.1 |
| Call graph: `(errors shen.yacc-syntax)` | 3.2 | 1.1 | 8.1 |
| Call graph: `(reaches shen.repl X)`, 511 answers | 8.0 | 6.9 | 10.5 |
| Kernel analysis: `(dead X)`, `(depth F D)` | 1.8 to 2.2 | 0.9 to 1.0 | 1.2 to 1.3 |

- **Kept.** A selective query costs a fraction of a run: 400 times less for one node's paths, 12 times for what reaches `=`. The first query of a pattern rewrites and compiles, 1 to 3 ms. A query loads its facts afresh each time, which bounds the gain on the small analysis, whose run is mostly loading.
- **Where it gains little:** `(path X 7)` demands the paths into every node that reaches 7, which in a graph this connected is most of `path`. That is magic sets, not this code: Soufflé's take 431 ms there, against its 664 without them, and ours 75.
- **Against Soufflé,** the same facts, its compiled programs, startup taken away, best of seven: `(path 1774 X)` 1.3 ms with `--magic-transform=*` against 0.3 here, warm, and 422 ms without the transformation. Its transformation did not apply while the answer fed a count, as the query was first written, so that form showed no gain at all; `--show=transformed-datalog` explained it.
- **Complete relations are whole:** a relation read under a negation or an aggregate keeps its own rules, with all it depends on, and no copy reads it. Copies of it would need demand through the negation, which also risks a cycle through negation in the rewritten program; computing it whole is always stratified and correct, and the analysis rows show it costs little where those relations are small.
- **Not done:** demand for a database that `datalog.add` keeps current. A query is a run of its own (done later, under "A database by demand, and asking by index").
- **Checked:** fixtures with recursion, mutual recursion, negation, aggregates, records and constants in heads, and on each of the 300 generated programs a query of a random relation, with constants, repeated variables and `_`, against the reference. Planted, copies never read fail 20 checks, copies without their relation's facts 133, negated relations not made complete 2, a magic rule passing its head's values in place of its atom's raises, and an adornment reversed is refused by the checker. Leaving out what a complete relation depends on passed until a fixture negated a relation whose own dependency is derived; it fails that one now.

## More functions in rules (2026-11-08, Apple M3 Max, against the commit before)

Integer `/` and `%`, truncating toward zero as C and Soufflé do, `band`, `bor`, `bxor`, `bshl` and `bshr`; on strings `cat`, `strlen`, `substr`, `to-number` and `to-string`; and the `mean` aggregate, truncated. About 150 lines of code.

- **Division and strings stay KL.** A kernel has no word division, and cannot intern a string it makes. Division natively would be a new instruction in the JIT, which on x86-64 must also keep a zero divisor and the most negative number divided by -1 from trapping, and the checker of hand-written code would have to enforce that; for the rare rule that divides it was left out, by Wirth's rule. So a plan that divides, takes a mean, works on strings or shifts by other than a constant from 0 to 31 is generated as KL from the start, and is not counted as a fallback. Bit operations by constants stay native. Over 200,000 tuples: `(* X 3)` 14.9 ms natively and 17.1 as KL, `(band X 1023)` 13.5 natively, `(/ X 3)` 30.6, about 75 ns a division by long division in Shen, as there is no truncating division to call; most of the rest is loading the facts. 20,000 `cat`s take 5.9 ms and `strlen`s 4.5, loading included.
  - **The runtime's division in KL** (2026-12-05, Apple M3 Max, against main 9e978440 with its `lib/`). `shen-jit.quotient` and `shen-jit.remainder` truncate toward zero and raise on a zero divisor, which `arithmetic` tests first; the long division above, `quot`, which `/`, `%` and `mean` called, and the estimator's `quotient` by repeated subtraction, are gone. Three rounds alternated: the rule `(= Y (/ X 3))` over 200,000 tuples 26.8 to 34.5 → 13.8 to 23.3 ms, and a million divisions through `arithmetic` 73 to 83 → 9.3 to 10.2 ms.
- **No value, not an error.** Division by zero and `to-number` of what is not an integer first raised, as overflow does. The reference evaluates a rule's bindings before its comparisons, and the planner promises no order either, so `(!= B 0)` could not guard `(= Q (/ A B))`: the first fixture raised. Now they give `[]`, never a value, and a binding or comparison that meets it does not hold. Overflow still raises: there the value exists and 32 bits cannot hold it.
- **Shifts are total:** `(bshl A B)` is A times 2 to the B, rounded down, a negative B shifting the other way, so that no count is undefined; overflow raises as for `*`. `substr` keeps what of its range the string has.
- **Not done:** real numbers, as columns are 32 bits.
- **Checked:** fixtures against tables computed in Python, every evaluator agreeing, and generated programs whose arithmetic now draws from all ten integer operations, a divisor sometimes 0, and whose aggregates include `mean`: of 300, 17 to 25 use each operation and 1 a mean. They agree with the reference, KL joins, adds and removals, and with SWI-Prolog, which reads `/` as `//` behind a guard that the divisor is not 0, `%` as `rem` and mean as a sum over a count. Planted, a quotient rounded down fails 12 checks, `band` as `bor` 16, an unsigned `bshr` raises, an undefined assignment bound to 0 26, `substr` from 0 6, and strings left out of the values vector raise. Division by zero as 0 and a mean rounded down passed until two fixtures were added: a remainder with no guard and a mean of negative numbers; they fail 6 and 5 now. The workloads, which use none of this, are within noise.

## Equivalences by union-find (2026-11-08, Apple M3 Max, against the same closure as rules and Soufflé 2.5's eqrel)

`(relation same [symbol symbol] equivalence)` holds the reflexive, symmetric and transitive closure of what it is given. Its record holds a union-find, each value's root and each root's members; merging a round's tuples joins their classes, the smaller into the larger, and adds the pairs that makes, which the next round reads as new. About 55 lines of code.

| ms, random graphs of 3,000 nodes | 1,500 links | 2,500 links | 3,000 links |
| --- | --- | --- | --- |
| Pairs in `same` | 45,401 | 3,922,045 | 5,727,183 |
| The closure alone, union-find | 8.7 | 728 | 1,134 |
| The same as three rules | 73.7, 3,560,604 derivations | not run | not run |
| Soufflé's eqrel, alone | 1.1 | 1.2 | 1.4 |
| With a join reading it twice, union-find | 10.7 | 1,244 | 2,016 |
| The same, Soufflé | 8.2 | 787 | 1,335 |

- **Kept: the pairs are stored.** Kernels, indexes and deltas need nothing new, and deltas are exact, the pairs a join made. Against the closure written as rules it is 8.5 times as fast on small classes, which derive each triple, and classes of thousands, at billions of derivations, finish at all.
- **Not done: storing classes and not pairs,** as Soufflé does (done later, under "Equivalences as classes"). Its closure costs nothing to speak of at any size, where ours spends about 190 ns a pair adding both directions from Shen: 1.1 s for a class of 2,400. Joins that read the pairs pay for them either way, 1.6 times Soufflé's time here. Storing classes would need new code for every kind of step a kernel takes, scans, lookups, probes, negation and folds, natively and in KL, and deltas of their own. A cheaper step, if large classes come up in real use: a kernel that adds a class's pairs from its members in bytes, which might take a third of the time.
- **Demand** computes an equivalence whole, as it does what is negated: a copy of it would not be closed.
- **Checked:** fixtures with facts, rules into an equivalence, congruence closure through one, adds and removals and demand queries, and generated programs that sometimes declare a relation of two columns of one type an equivalence, 31 of 300, against the reference, which adds the three rules, and SWI-Prolog, given the same rules. Planted, pairs added one way fail 283 checks, no reflexive pair 311, only the first new tuple joined 257, demand copying an equivalence 1, and members or roots of the smaller class left behind raise.

## The order of the gaps, and fact files (2026-11-08, Apple M3 Max, against Soufflé 2.5)

- **Reordered:** choice and subsumption, which keep one tuple per key, lattices, which keep the least upper bound per key, and deleting and rederiving all need a tuple to be replaced or deleted, where storage only grows. They come later and together, so that one decision about storage serves all three; fact files, provenance and index sharing do not depend on it and come first.

`(datalog.read-facts Name Rel Path)` and `(datalog.write-facts Db Rel Path)`: a line a tuple, fields apart by tabs, or by commas with RFC 4180's quotes for a `.csv` path, each field read as its column's type says, records as Shen reads them. About 120 lines of code.

| ms | Ours | Soufflé compiled |
| --- | --- | --- |
| Reading 1,388,324 lines of two integers, 12 MB | 163, and 171 to load | 309, loading included |
| Writing them | 455 | |
| The kernel's 4,730 calls, two symbols, read and written | 1.2, 4.5 | |

- **Fields are byte ranges until their type is known:** integers are parsed from the bytes and only symbols, strings and records make a string. Making a string for each field and parsing integers from it took 457 ms to read the same file.
- **Writing is bounded by the runtime:** `pr` writes a string a byte at a time, finding its end by an error caught at each character, and `write-byte` costs about 19 ns a byte; joining lines into chunks before writing changed nothing. Building the lines takes about a third of the time. A primitive that writes a buffer at once would remove the rest; the I/O library writes through the FFI, which Datalog does not load.
- **A tab-separated file refuses what it cannot hold:** a tab or a line break in a field raises when written, as reading it back would split the line.
- **Checked:** round trips of symbols, strings with commas, quotes and tabs, integers at both ends of 32 bits and records of two constructors, in both formats; carriage returns and blank lines; and errors naming the line for a wrong field count, a bad integer, a record of the wrong shape and an unknown relation.

## Explanations (2026-11-08, Apple M3 Max, against the commit before)

`(datalog.explain Db Tuple)` gives a proof: a rule as written and a proof of each tuple its atoms read, down to the facts given. About 75 lines of code.

- **Nothing recorded per tuple.** Soufflé's provenance stores a rule and a height with each tuple, which here would be two more stores in every insert of every kernel and 8 more bytes a tuple, paid by every run for an occasional question. Instead each merge has a number, larger than any before it, and a relation keeps the numbers of the merges its tuples came in, a list as long as its rounds. A round derives only from tuples merged before it, so for a tuple that is not a fact, a rule instance whose atoms' tuples were all merged strictly earlier exists, the one that derived it; the search finds one and explains its tuples the same way, which ends, as the numbers fall, and never goes round in a circle. Explaining searches the relations it touches: 86 ms for a path among 1,388,324, and 228 ms for a call depth in the kernel analysis, where each step reads the whole of `calls`. An index by bound column would cut that; for a question asked by hand it was not worth the code.
- **Probes read what scans read.** A probe of a relation's table, for a whole tuple, also saw tuples added earlier in the same round, so a derivation could read a tuple merged with it, and no strictly earlier instance need exist. Probes now stop at the merged tuples, as scans and chains do, and a tuple found only that way is derived in the next round instead. Triangles, all probes, took 10.3 to 11.1 ms against 10.0 to 10.7, within the noise; workloads without probes are unchanged. No test could show it was needed: in the shapes tried, eight namings of a rule that probes a relation an earlier rule of the same round adds to, the component's order merges the probed relation first, and explanations hold without it. It is kept so that the order holds by construction, and not by that.
- **The test suite** had grown from 2.1 to 6.8 s with queries by demand, which ran the reference evaluator over a chain of 60 nodes, cubic, once per query, and compiled kernels for a rewritten program on each generated query. With a chain of 25 and the generated queries on KL joins, which compile faster and test the rewriting as well, it takes 3.0 s, explanations included.
- **Checked:** every tuple of nine fixtures, four of each relation of each of 300 generated programs, and a tuple after an add, explained and the proof checked against the reference: each rule instance holds there, conditions included, down to the facts. Planted, allowing an atom's tuple from the same merge overflows the stack in a circular proof, reading a range's merge one place off and not taking facts first find no derivation, and ignoring conditions fails 13 checks.

## Index sharing, rejected (2026-11-08, Apple M3 Max)

Soufflé chooses a few sorted orders so that one serves several searches: an order on columns (a, b) answers a search on a. Here an index is a hash table on a set of columns, with a chain per key; it cannot answer a search on fewer columns, but an index on fewer columns could answer one on more, with a check of the rest on each tuple of the chain. Separately, indexes stay once started, so one that a re-plan stops using is still kept up as its relation grows.

- **What there is to gain:** building and keeping up every index, timed around each merge's indexing, took 8.0 to 8.7 ms of points-to's 480 to 790 ms in its three orders, 1.0 to 1.8%, with 10 or 11 indexes over five relations, two of them on `hpt`, by its first column and by its first two; 0.03 ms of the sparse closure's 90 and 0.5 of the nonlinear closure's 152.
- **Rejected:** sharing could save at most that, and would make every lookup that used a narrower index walk a longer chain, checking the columns it lacks, which is the inner loop. Dropping indexes a re-plan leaves unused saves part of it, at the price of building one again if a later plan wants it. Neither is worth the code while upkeep is under 2%. Memory is where sharing would show: `hpt`'s second index holds 681,172 chain entries and a table of 2 million slots, about 19 MB, which nothing measured has made a problem.

## One tuple a key: min, max and choice (2026-11-08, Apple M3 Max, against Soufflé 2.5's subsumption)

`(relation dist [symbol integer] min)` keeps, for each key, the columns before the last, the tuple whose last column is least; `max` the greatest; `choice` the first derived. About 160 lines of code.

- **Decided: a second table by key, and dead tuples left in place.** Storage only grows, and every kernel reads a relation as a range of tuples. The key table's entry points at the best tuple so far: an insert that is not better is refused, natively, and one that is better is added and the entry moved, leaving the other dead where it was. Nothing that reads a relation changes. Within its own recursion a dead tuple can be read, which only derives what is no better, refused in turn; when the component is done the relation is made again from the live tuples, so later components never see a dead one. The same decision serves lattices, of which min and max are two, and leaves deletion, for deleting and rederiving, to compaction as here.
- **Rejected before building: deleting or overwriting in place.** A tuple overwritten in place would leave the hash table and every index pointing at a different tuple, and one deleted would need tombstones checked in every scan, probe and chain of every kernel, programs that never delete included. Compacting the whole relation at each round would cost its size every round.
- **A finding while testing:** an add that improves a key rebuilds the relation, so the positions an add goes on from no longer hold, and a reader may hold what followed from the value replaced. A component that reads such a relation once it has changed is now evaluated again, as one that negates a changed relation is. The fixtures found it: two of six evaluators, the two that add, missed tuples.
- **Shortest paths from one node,** random graphs, weights 1 to 100, checked against Dijkstra's algorithm, written apart, by count and sum of distances:

  | ms | Ours | Soufflé compiled, subsumption |
  | --- | --- | --- |
  | 2,000 nodes, 10,000 edges | 1.9 | 10.3 |
  | 20,000 nodes, 100,000 edges | 23.5 | 137.9 |

  The large one makes 74,272 derivations for 19,848 distances, in 21 rounds. Soufflé's subsumption deletes in its B-tree; we refuse at the key table and compact once.
- **Semantics:** a relation in the same recursion as a min or max relation may hold what follows from a value later replaced, as in Soufflé, where a subsumed tuple's consequences also stay; relations after it see only the best. `choice` depends on the order of evaluation, so its tests check what holds of any choice: one tuple a key, each derivable.
- **Checked:** fixtures, 30 random weighted graphs through native and KL joins, adds and removals, against the reference, which keeps the best of each key round by round, signed values at both ends of 32 bits, demand queries, explanations, and errors. Planted, a min that keeps the larger and a key entry left behind hang, as nothing stops paths around cycles, no compaction fails 101 checks, an unsigned comparison 5, once negative values were added, readers grown and not evaluated again 2, and a key table not grown raises.

## Lattices (2026-11-08, Apple M3 Max, against the commit before)

`(relation reached-by [integer integer] (lattice F))` keeps for each key the least upper bound of its values, by `F`, a Shen function of two integers. It is the relation of one tuple a key of the entry before, whose better tuple is the bound of the old value and the new: no new storage. About 40 lines of code.

- **Rules that add to a lattice are KL,** as a kernel cannot call `F`; KL calls it inline. Bit sets for which of 30 starts reach each node of a random graph, 20,000 nodes and 60,000 edges: 148 ms, 527,935 derivations for 18,858 tuples, where the same as pairs, one per start and node, natively, takes 53 ms for 527,918 tuples. The first version went through a Shen function for each insert, finding the kernels it called by name, and took 528 ms.
- **Not done: native joins for `bor` and `band`,** which would make bit-set lattices native: 32 bits make small sets, and the KL path is 2.8 times the pairs, with 28 times fewer tuples.
- **The reference stratifies them:** a rule that reads a relation of one tuple a key from outside its recursion is now a stratum after it, as one that negates is, since the reference evaluated such a reader with the relation while its values were still rising, and kept `known(15)` from a constant that later became the top. The engine evaluates readers in later components already. Within one recursion, results of other relations depend on the order of evaluation in both, and the tests do not compare them.
- **Explanations** give `[Tuple lattice]` for a value joined from others, which no single rule instance derives.
- **Checked:** two lattices, the union of bit sets and a flat lattice for constant propagation, by hand and on 20 random graphs, through native and KL joins, adds and removals, against the reference, and explanations and a demand query. Planted, storing the new value instead of the bound fails 117 checks, readers in the same stratum as the lattice in the reference 2. Generating lattice plans natively first only falls back to KL, which changes no result.

## Deleting and rederiving, rejected (2026-11-08, Apple M3 Max)

`datalog.remove` evaluates again each component a removal reaches, which costs about a run of it: 98 ms to remove one edge from the sparse closure, whose run takes about 90. Deleting and rederiving would delete everything with a derivation through the removed facts, rebuild the relations without it, derive again what still holds, and go on semi-naively from that.

- **What it would delete,** for a removed edge from A to B, every tuple from what reaches A to what B reaches: over 20 edges spread across the sparse closure, half of them 1,385,804 of its 1,388,324 tuples, the giant cycle, and the others 1 to 9,208; over 20 calls of the kernel's call graph, most under 400 of 125,617 and two 116,963.
- **The floor is rebuilding:** storage only grows, so deleting means making a relation again from what is left. Copying the closure's 1,388,324 tuples into a new relation from Shen took 89.5 ms, about a run; a kernel might take a third of that.
- **Rejected:** for the half of removals that delete little, the gain is at most about three times, all of it the rebuilding's floor; for the other half, deleting nearly everything and deriving it again costs about two runs, where evaluating again costs one. Deleting without rebuilding needs tombstones, checked in every scan, probe and chain of every kernel, programs that never remove included, which the relations of one tuple a key were designed to avoid. Counting derivations instead, for relations outside recursion, would need a count kept with every tuple. If removals from large relations that reach little turn out to matter, a removal could choose between the two by the size of what it would delete, which it can count first, as here.

## End to end: a dependency analyser (2026-11-08, Apple M3 Max)

`example-apps/depends`, the plan's whole program: it reads Shen and KL files, and one `defdatalog` of 18 relations and 21 rules gives what calls what, which files depend on which, the files in a cycle as an equivalence, recursion, dead and external functions by negation, the most called by a count, and each function's depth from the roots as a `min` relation, which ends with no bound though calls go round in cycles; a record says where each function is defined. `--reach F` asks by demand, `--why F G` explains, and `--out DIR` writes tab-separated files. It is saved as one executable of 3.0 MB, here from a debug build, with `shen-jit.save-executable`. About 130 lines of code.

- **On the kernel's 23 KL files:** 1,126 functions, 6,653 calls, 155 file dependencies, 13 files in one cycle and 438 recursive functions; 294 functions live from `shen.shen` and `eval`, the deepest 13 calls down. A report takes 0.10 s for the whole process, reading the files included; `--reach shen.typecheck`, 421 functions, 0.09 s.
- **What it found:** nothing in the library needed a change. One thing in its use: `datalog.ask` and `datalog.query` read their pattern as written, so `(datalog.query P Facts (reaches F X))` inside a function treats `F` as a Datalog variable and answers for every function; the analyser builds the pattern for `datalog.solve` instead, and the reference now says so. Read through Shen's reader, a file's macros are applied before the analysis sees it: `(input+ number)` is two calls.
- **Tested** by `example-apps/depends/test.sh`, which `make test-datalog` runs: it builds the executable, checks the report, a demand query, two explanations, the files written and a bad option over a fixture whose answers are written by hand, and that it finds every function, by name, the kernel's KL defines. It adds about 0.9 s.

**Explaining one dependency** (2026-12-12, macOS arm64, against `5cbbeacb`). For
`depends --why F G`, start with calls to `G` and follow callers back. The recursive rule still
explains the calls in order from `F`. On the 23 kernel KL files the report derives 201,795 reachable
pairs. An explanation ending at `cn` needs 622, at `pr` 578, at `map` 574 and at an absent name none.
Across 16 questions the prototype's median CPU for the whole command fell from 119 to 89 ms,
alternating the order on a busy machine. Sorting by negative count and name with `datalog.sort`
also removes the private sort. This alone saved no time.

All 16 explanations and all 117 pairs on two fixtures matched the original, including cycles,
missing names and equal length alternatives. The reports with and without roots, a reach query,
mixed options and all 13 exported relations also matched byte for byte.

## Against Soufflé after the gaps (2026-11-08, Apple M3 Max, Homebrew's Soufflé 2.5 on one thread)

`make bench-datalog-souffle` on the branch's last commit, its interpreter left out, at a load of 3 to 5 from other work, so that each time is a little high. Every result Soufflé finished matches ours.

| ms | Ours | Soufflé compiled |
| --- | --- | --- |
| Closure, sparse | 103.5 | 448.4 |
| Closure, dense | 6.5 | 39.4 |
| Nonlinear closure | 164.1 | 690.3 |
| Same generation | 11.6 | 56.1 |
| Mutual recursion | 0.2 | 0.9 |
| Skewed join | 109.5 | 107.5 |
| The kernel's call graph | 7.8 | 46.4 |
| Points-to small, order a / b / c | 109.5 / 141.1 / 111.2 | 1,436.6 / over 40 s / 234.6 |
| Points-to large, order a / b / c | 486.9 / 643.9 / 485.3 | 16,820.3 / over 40 s / 974.2 |

On one thread, ahead everywhere but the skewed join, which is even, and the shortest runs, under Soufflé's startup. With the entries above: records, 536,345 routes in 54 to 64 ms against 290 to 320; shortest paths 23.5 against 137.9; one node's paths by demand 0.3 against 1.3 with its magic sets; reading 1.39 million facts 334 against 309.

## Writing a buffer at once (2026-11-08, Apple M3 Max, against the commit before and Soufflé 2.5)

`shen-jit.write-bytes B I N Stream`, a primitive, writes a range of a byte buffer by one `fwrite`. The kernel's `pr` writes a string a byte at a time and finds its end by an error caught at each character, about 27 ns a byte, and `write-byte` takes a call a byte, about 19 ns; joining lines into chunks for `pr` changed nothing. It is the last primitive, so no other's number moves; Shen/Scheme as the host makes the same generated files.

- **Fact files:** `datalog.write-facts` writes each line through it, 275 ms for the sparse closure's 1,388,324 lines against 455. Soufflé 2.5's compiled program writes the same relation in about 276 ms, its run with the output less its read, as without an output it skips the read too. Building the lines, decoding each tuple and its numbers into text, is most of what is left.
- **Not done:** `pr` itself through it. Every program's output would gain, but `pr` is the kernel's, and an override must agree with it under `make test-overrides`; worth its own change (done later, under "Kernel overrides").

## Native bit-set lattices (2026-11-08, Apple M3 Max, against the commit before)

`(lattice bor)` and `(lattice band)` name the bit operations, not a Shen function, and kernels join them: the new value goes in a register, is joined with the key's old one, and the tuple is added only if that changed it. The probe by key is now one function that `min`, `max`, `choice` and these share, given what to do with the old value. About 25 lines of code.

- **Bit sets for which of 30 starts reach each node,** the workload of the lattices' entry: 97.9 ms natively against 148 through a Shen function, for the same 527,935 derivations into 18,858 tuples; the same as pairs, one per start and node, takes 55 ms but keeps 28 times as many tuples. A derivation probes the key table and, when the bound grows, the relation's own table too, and leaves a dead tuple behind, which is what is left of the difference.
- **Checked:** both lattices by hand, against a Python fixpoint, and on 20 random graphs through every evaluator against the reference, and that each of their plans is a kernel. Planted, `band` computed as `bor` raises in the generated programs and the joined value not kept fails 144 checks. Adding a tuple whose bound did not change is harmless, as the relation's own table already holds it, so leaving out that test changes nothing but a probe.

## Equivalences as classes (2026-11-08, Apple M3 Max, against the commit before and Soufflé 2.5)

An equivalence keeps its classes and not their pairs. Rules still add pairs, to the relation's own storage, which each merge empties into the union-find; the classes that changed are then laid out at the end of a buffer of five words a position: a value, its class's range of positions, and the range of the part of it that was one class when last laid out. A class's pairs are its range, the old ones a value's part and the new ones the rest, so semi-naive evaluation reads old and new pairs without storing any; a table by value finds a value's position. Kernels scan and look up classes natively, a member check being two probes and a comparison of the classes' starts; a negation or an aggregate over an equivalence is KL. A class that changes moves to the end, leaving holes with empty ranges, and every class is laid out again when the holes would outnumber the values or the buffer or the table is full. About 350 lines of code, most of them the layout and the kernels' steps over classes.

Best of two runs each, alternating, at a load of about 4 from other work, so that each time is a little high:

| ms, random graphs of 3,000 nodes | 1,500 links | 2,500 links | 3,000 links |
| --- | --- | --- | --- |
| Pairs in `same` | 45,401 | 3,922,045 | 5,727,183 |
| The closure alone, pairs | 9.4 | 752 | 1,146 |
| The closure alone, classes | 1.1 | 2.8 | 4.1 |
| Soufflé's eqrel, alone | 1.1 | 1.2 | 1.4 |
| With a join reading it twice, pairs | 10.8 | 1,248 | 2,088 |
| The same, classes | 2.4 | 173 | 374 |
| The same, Soufflé | 8.2 | 787 | 1,335 |

- **Kept.** The closure costs what Soufflé's does on small classes and 3 times as much on a class of 2,400, where pairs cost 800 times as much; the join is 4.5 to 7.2 times as fast as with pairs, and 3.4 to 4.5 times Soufflé's speed. A class takes room in proportion to its values, up to 112 bytes each in the buffers and three dictionary entries, where its pairs took 8 bytes each, k squared of them: 46 MB for a class of 2,400.
- **The join order changed with the storage.** At first the small join took 16.6 ms against 11.8: the planner estimated a lookup by the mean class size over values, 24, below its guess for `link`'s index, not yet built, of 32, and read `(same W X)` before `(link Y W)`; but X is in Z's class, so it walked the giant class once more for each of its values. Pairs escaped only because their own guess for an index not yet built was 128. A lookup is now estimated at the class size averaged over pairs, the sum of the cubes of the sizes over that of the squares, exact for classes of one size and near the largest when one dominates, as a join's keys do: 2.4 ms.
- **Laying out every class again was a trap.** The first version did so whenever one changed: one class growing by a value a round for 200 rounds, beside 50,000 that never change, took 2,818 ms against 108 with pairs. Only the classes that changed move now: 92 to 129 ms against 103 to 117; beside 5,000, 17 to 21 against 13 to 15; alone, 10 to 11 against 8, as a growing class is laid out whole each round, k squared in all, as its pairs were. The inbox also goes back to its first size when emptied: kept at the size the facts gave it, it was cleared every round, about 0.1 ms a round here. The room this keeps for growth, twice the values and a table for four times, costs the closure alone a little: 1.0, 2.1 and 2.8 ms when laid out exactly.
- **Checked:** the fixtures, generated programs against the reference under every evaluator, and SWI-Prolog. Three planted under-reads of old pairs passed every check until a fixture was added whose classes change early, one in the round after the other, in a component that keeps growing and reads their old pairs later, by a scan and by a member check. Now old ranges not reset when nothing changed fail 1 check, the classes changed in the round before not made old 10, a native old member check that never holds 4, KL old pairs read as none 2, and holes not made, or the table not told where moved values went, raise. Over-reads, old pairs read as all and new ones scanned from the first position, and a full layout every time give the same answers more slowly, and pass.
- **Not done:** negation and aggregates over an equivalence natively, which are rare and KL (done later, under "Negation and aggregates over classes"); and the layout is Shen over dictionaries, which a kernel could place if a workload shows it costs (rejected later, under "Laying out classes natively").

## Fact files as bytes (2026-11-08, Apple M3 Max, against the commit before)

`datalog.relation->bytes` makes a relation's whole file as one byte buffer, and `datalog.bytes->facts` parses such bytes, so that a program can write and read its files with the I/O library, which reports a failure as a value and uses no kernel stream. `datalog.read-facts` and `datalog.write-facts` stay, over them, as conveniences with Shen's files. The dependency analyser's `--out` writes through `io.write-file`, and its test skips that on a static build, which cannot load the C library the I/O library's files need. About 20 lines of code.

- **Writing the sparse closure's 1,388,324 lines,** two runs each: 235 ms against 252 to 259, a line at a time. The file is written once every line is made, so a field a tab-separated file cannot hold now raises before the file is opened, and leaves it as it was.
- **Reading is the same code,** but timing it showed how much the collector's moments weigh: passing the bytes before the program's checks, in place of after them, took a second read in one process from 155 to 187 ms, the first going from 169 to 165, the same in three rounds. Making the bytes after the checks, as before, gave 158 to 172.
- **Scans by `bytes`** (2026-12-05, Apple M3 Max, against main 006b824b with its `lib/`). A field's end, a quote, and whether a field written needs quotes or cannot be written are `bytes.span` and `bytes.find` over classes made as the code is read, where they were loops in Shen a byte at a time. 100,000 rows of an integer, a symbol and a string with a comma, best of five, three rounds alternated: reading tsv 27.9 to 28.9 → 23.5 to 24.2 ms and csv 28.2 to 29.4 → 24.5 to 25.5, writing tsv 34.1 to 35.6 → 20.2 to 20.5 and csv 32.3 to 33.8 → 24.4 to 24.8. Three lines fewer.

- **Read strings directly** (2026-12-11 and 12, macOS arm64, against c25f5948). The parser can scan
  the string read from a file and `copy-bytes` can take a formatted row as its source. Dropping the two
  `string->bytes` calls took five TSV encodes of 126,304 kernel call graph rows from 79.9 to 67.3 ms
  (median of six alternating rounds). Reading showed no consistent gain. The whole `depends --out`
  command on 23 kernel files took 127.2 to 123.1 ms (medians of twelve rounds). All 13 files matched.
- **Left out** (same runs). Summing the lengths directly took 123.3 ms. Keeping the lines in reverse
  with their byte count and filling the buffer from the end took 121.4 ms. The two edits above saved
  most of the time and kept the forward copy. **Rejected** gathering spans between escaped quotes.
  Over the latter exporter this took 16 exports of ten rows containing 1,024 quotes each from 61.3
  to 4.2 ms, but 50 exports of 5,000 rows with two quotes each from 31.8 to 39.8 ms. Reading those
  ordinary rows also slowed from 37.4 to 40.3 ms (medians of eight rounds).

## Negation and aggregates over classes (2026-11-08, Apple M3 Max, against the commit before)

A negated atom of an equivalence and an aggregate over one were KL, which asks for a list of the pairs it reads. Kernels now do both over the classes: a negation leaves its block when a value has a position, or two values' classes start at one place, or for no column known when there is any position; an aggregate walks a value's class, every position and its class, or checks two values' one pair. About 30 lines of code.

- **A program of each over the 3,000-node graph whose largest class has 2,400 values,** 5,727,183 pairs, with 100,000 random pairs to test: the size, by `count`, of each of 2,593 values' class, the pairs that are not in one class, the values in none, and the count of all pairs. 919 ms as KL, 3 of 7 plans kernels, against 18.3 ms, 7 of 7, with the same answers.
- **Checked:** a fixture of each shape, negated with no column known, one and both, and `count`, `sum`, `min` and `max` with each, against answers written by hand and every evaluator, and that every plan is a kernel; and the generated programs and SWI-Prolog. Planted, two values in one class never found fails 9 checks, a value never found 8, an empty equivalence's test inverted 8, a class read as its old part 12, columns swapped 12, and positions read only from where the changed classes start 0, until the fixture's equivalence was made recursive, so that it settles before it is read: 8.
- **An unreachable exit:** in the first version one plan fell back to KL, as the probe of a negated value ended its loop after the found case had left the block already, which the assembler refuses. That version took 1,177 ms, more than KL alone; why was not looked into, as the fix made that plan a kernel too.

## Class sizes kept, and old classes found by position (2026-11-08, Apple M3 Max, against the commit before)

A larger equivalence, 200,000 random links among 300,000 values, whose largest class holds most of them and 18,540,343,824 pairs, took 6.5 s to close. Sampled, 98% of it was `length` on the members lists, as each join measured both classes, the largest at over 100,000 values. Each root's class size is now kept beside its members, so a join costs the smaller class. That left the layout at about a third, most of it remembering each value's root in a dictionary, so that the next layout could tell which part of a class it was in; that is where its position's class starts, which the table by value finds, so the dictionary is gone. A class whose values are all new is one part, not grouped by a dictionary of its own. Three lines fewer.

| ms | Before | After |
| --- | --- | --- |
| The closure of 200,000 links | 6,520 to 6,560 | 195 to 207 |
| The closure alone, 2,500 and 3,000 links of the 3,000-node graphs | 2.6 to 2.8, 3.8 to 3.9 | 1.5, 1.7 (Soufflé 1.2, 1.4) |
| A join reading them twice, best of five, three rounds | 163 to 167, 331 to 344 | 163 to 179, 329 to 337 |

- **Of the 200,000 links' 222 ms,** under timers, joining classes takes 139 and laying them out 52; of a full layout, finding each value's old class 13 ms, writing the positions 8 and the table 2.6, the rest the lists and dictionaries of the classes that changed.
- **A shortcut first counted a class of new values as unchanged,** which put it before the changed ones, where no new pair is read; the timers showed it, as remembering roots fell to nothing, and planted, it fails 32 checks.

## Laying out classes natively, rejected (2026-11-08, Apple M3 Max)

A kernel could write a layout's positions, where Shen writes five words a value. Measured under timers on the largest equivalence above, 200,000 links among 300,000 values, after class sizes were kept: of 222 ms, joining classes takes 139 and laying them out 52, and of a full layout, writing the positions takes 8 ms and the table by value 2.6, already a kernel. The rest is the lists and dictionaries of the classes that changed, and finding each value's old class by the table, which a kernel cannot do from Shen's dictionaries. A kernel for the positions would save at most 8 ms in 222, about 4%, for a new kind of kernel: rejected. What would move this workload is the union-find itself, 63% of it, kept in bytes with a native table from values to roots; not tried.

## A database by demand, and asking by index (2026-11-08, Apple M3 Max, against queries run afresh and the commit before)

`(datalog.demand-db Name Facts)` answers `datalog.ask` and `datalog.match` by demand, keeping, for each adornment asked, a database of the rewritten program. A later query of that adornment adds its constants as a fact of the magic relation, which `datalog.add` takes from what grew, so only what it reaches anew is derived; adds and removals go to every kept database. Asking any database now reads the tuples a pattern may match by an index on the columns of its constants, started by the first such question and kept by later adds, found by the index's table and walked along its chain, where it read the whole relation. About 70 lines of code.

| ms, the sparse closure's 2,000 edges over 3,000 nodes | Afresh, `datalog.query` | Demand database | Run, then `datalog.ask` |
| --- | --- | --- | --- |
| 200 queries `(path K X)` of random K, 97,980 answers | 59 to 63 | 14 | 92 to 98 for the run, then 7.4 to 7.9; before, 3,960 |
| 20 adds of an edge, each followed by `(path K X)` of one K, about 1,150 answers each | 7.1 to 7.3 | 1.3 | 17.6 to 18.1; before, 461 to 465 |

- **Reading every tuple was the cost,** in both columns. The demand database's answering copy holds the answers to every query before, so reading all of it and matching made the 200 queries 177 ms, three times running them afresh: 135 of that was reading tuples, 26 matching and 12 the adds. A full database read all of `path`'s 1,388,324 tuples for each question, 21.6 ms; the 20 adds themselves take 8.9 ms. The index costs 7.2 ms to start on `path`, a third of one whole read.
- **An index a question starts stays,** kept by every later add of that database, which costs memory and a little upkeep; another run of the program starts it only if asked. A pattern with no constant reads the whole relation, one of only constants is a probe of the relation's table, and an equivalence's is read whole.
- **Only asking:** other questions of a demand database, `datalog.count`, `datalog.tuples` or `datalog.explain`, raise; its queries' constants stay as facts, so it grows with the patterns asked.
- **Checked:** a fixture querying, adding, querying another pattern and removing, against the reference on the facts at each step, and that a query computes only what it reaches; and on each of the 300 generated programs, a demand database of a third of the facts, two random queries, the rest added, one asked again, and the middle third removed, against the reference, beside the asks of every other test, now by index. Planted, adds that skip kept databases fail 194 checks, removals that skip them 76, later queries that add no constants 23, and a chain read only to its first tuple 37.

## Classes as cells (2026-11-08, Apple M3 Max, against the commit before, two alternating rounds)

The union-find kept three dictionaries, a value's root, a root's members and a root's size, so a join took about fifteen dictionary operations. Each value's entry is now its class's cell, holding the root, the size, the members and whether it changed since the last layout, shared by the members: a join looks each value up once, re-points only the smaller class's values, and the changed classes need no dictionary of their own to be counted once. About 5 more lines of code.

| ms | Before | After |
| --- | --- | --- |
| The closure of 200,000 links among 300,000 values | 198 to 203 | 102 to 134 |
| The closure alone, 1,500, 2,500 and 3,000 links of the 3,000-node graphs | 1.07 to 1.10, 1.43 to 1.46, 1.67 to 1.70 | 0.50 to 0.53, 0.76 to 0.79, 0.88 to 0.89 |
| A class growing over 200 rounds beside 50,000 that do not change | 76 to 77 | 46 to 47 |
| A join reading the closures twice | 2.3, 165 to 182, 328 to 358 | 1.9, 156 to 171, 320 to 346 |

- **Against Soufflé's eqrel,** 1.1, 1.2 and 1.4 ms on the three closures alone, from the same machine's earlier entry: ours now takes less on all three, where pairs took up to 800 times as long.
- **Checked:** the Datalog tests, with the equivalence fixtures, the generated programs and SWI-Prolog. Planted, the smaller class's values left pointing at their emptied cell and an emptied cell keeping its size raise, the changed flag never cleared fails 87 checks, and a new value joining an old class not counted as a change 27.

## Kernels on x86-64 (2026-11-08, Ryzen 5 5600X in a Hyper-V guest, gcc 9.4, against an Apple M3 Max)

`make bench-datalog`'s rows on both machines, two rounds each, as kernels and with them turned off, so as KL, pinned to one core on the Ryzen. SLJIT gives x86-64 13 integer registers, of which the JIT keeps 5 scratch and 6 saved, which leaves word registers 2 machine registers; the others live in the native frame. On arm64 they have 11.

| KL time over kernel time | M3 | Ryzen |
| --- | --- | --- |
| Closure, sparse | 1.4 | 1.3 |
| Closure, dense | 1.6 | 1.5 |
| Nonlinear closure | 2.5 | 2.0 |
| Same generation | 1.8 | 1.7 |
| Skewed join | 1.4 | 1.3 |
| The kernel's call graph | 1.4 | 1.3 |
| Points-to, small and large, both orders | 1.5 to 1.6 | 1.5 to 1.6 |

- **Kernels gain there too,** 10 to 25% less than on the M3, most on the nonlinear closure. Whether the words in the frame are that difference was not measured: the guest has no hardware counters.
- **The Ryzen takes 1.4 to 2 times the M3's time,** as kernels and as KL alike: sparse closure 153 against 82 ms, points-to large 547 against 394.
- **Not done:** more machine registers for kernels on x86-64. A kernel calls nothing and catches nothing, so the saved registers the JIT keeps for loop slots and calls might go to words; that is a change to how the JIT assigns places, for at most the 10 to 25% above, and only on x86-64 (tried later and rejected, under "More registers and cached memory for kernels").

## More registers and cached memory for kernels, rejected (2026-11-08, Ryzen 5 5600X in a Hyper-V guest, gcc 9.4, and Apple M3 Max)

Two ways to give the Datalog kernels more of the machine, after the x86-64 measurement above. Each was timed on `make bench-datalog`'s rows as kernels, two rounds, alternating, pinned to one core on the Ryzen.

- **Two more registers for words on x86-64.** In the sparse closure's kernel, 59 of the 224 instructions of its inner loop read or write the native frame: the probe's position, the hash, and bases and lengths. A kernel calls nothing and allocates nothing, so the registers of the heap pointer and of the last result, S3 and S2, could hold its words, with the heap pointer waiting in the VM until the kernel returns. A rough version, which gave them to every loop of raw integers with more than fit and passed every Datalog test, made the kernels 3 to 9% faster: the sparse closure 154 to 157 → 137 to 146 ms, the nonlinear closure 258 to 263 → 239 to 245, the call graph 10.8 → 9.8, points-to 0 to 6%. Code written by hand that allocates or calls C broke under it, as `make test-native` showed, so a correct version must tell those apart and keep the heap pointer right through every slow path. Rejected: a special case in the JIT for one architecture's kernels, for at most 9%.
- **Eight cached memory objects in place of four.** Kernels reach more than four byte objects, the tuples, tables, metadata and indexes, and those past the fourth are checked again at each access, a load, a tag, a type and a length, about a dozen instructions. Caching eight made points-to 10 to 16% faster on the M3, large, order a, 414 to 432 → 348 to 350 ms, and the skewed join 4 to 8%; but the nonlinear closure took 155 to 177 ms against 141 to 156, as the cached bases and limits took registers from words. On the Ryzen nothing moved by more than 4%, the nonlinear closure slower. Rejected: a mixed trade on arm64 and none on x86-64. Choosing what to cache by how much loops use it, as registers are chosen, might keep the gain without the loss: tried next, under "Kept memory for eight parameters on arm64".

## Kept memory for eight parameters on arm64 (2026-11-08, Apple M3 Max and Ryzen 5 5600X in a Hyper-V guest, gcc 9.4, against the commit before)

What the entry above left untried, and what it turned up. Each change was timed on `make bench-datalog`'s rows as kernels, three rounds, alternating, pinned to one core on the Ryzen, and on the raw programs of `make bench-numeric`.

- **Choosing the four by use.** The JIT kept the first four parameters a loop reaches, in the order of the code, so the hottest could be left out. Weighted as registers are, each loop counting 8 times what is around it, points-to's busiest kernel kept memory weighing 17,992, 64, 9,344 and 512, and checked three that weighed 24,576, 14,336 and 8,192 at each access. Keeping the four most used made points-to 5 to 9% faster on the M3, and the sparse closure, same generation and the skewed join 4%, but the nonlinear closure 14% slower, 150 to 156 → 171 to 184 ms, and as slow with the code shifted. Its machine code showed why: the insert table's base, kept now, took the last register from the chain walk's position, which the loop writes and reads back at once, so each step of the walk went through a store and a load. The weights count the insert probe as a loop, eight times its chain, though it nearly always runs once.
- **Words before kept memory at the margin.** A base or limit never changes in a loop, so a load of one from the native frame waits on nothing; a word the loop writes, in the frame, puts a store and a load in the way of the next iteration. Counting a word twice what kept memory does fixed the nonlinear closure, and then keeping eight in place of four no longer cost it. Eight, in the order of the code, with words counted twice, against the commit before, both built from the same tree, on the M3: the nonlinear closure 153 to 159 → 132 to 139 ms, points-to large 429 to 448 → 351 to 376 (order a) and 518 to 590 → 448 to 470 (order b), points-to small 105 → 92 to 99 and 134 to 139 → 120 to 127, the sparse closure 90 to 101 → 81 to 93, same generation 11.1 to 11.4 → 10.4 to 11.1; the rest within 5% or a millisecond, and the raw programs within 1%, with the same checks. With eight kept, choosing them by use gained nothing more, so it was left out.
- **x86-64 left as it was.** There a kernel's words and memory share four registers, so any reweighting moved the top of the order, not its margin, and cost some loop. Words counted twice made the nonlinear closure 10% slower, 260 to 268 → 287 to 297 ms, whether four or eight were kept and in whatever order. Counting only limits at half, as `cmp` there takes one from memory, cost it 3% and the relaxation 20%, 53 → 64 ms. Eight kept in place of four moved nothing by more than 4%. So both apply only where eight or more integer registers are left for words (`MANY_GPRS` in `src/runtime/jit.c`), and x86-64 compiles the same code as before: the relaxation 53.0 to 53.2 ms against 53.0 to 53.1, the nonlinear closure 256 to 262 against 259 to 264.

## Carried words first on arm64 (2026-11-08, Apple M3 Max and Ryzen 5 5600X in a Hyper-V guest, gcc 9.4, against the commit before)

A word that a loop reads before it writes it is carried from one iteration to the next, and in the native frame its store and load stand in the way of each iteration. Timed as in the entry above.

- **On x86-64, rejected.** That entry left kernels there as they were, and the chain walk's position in the frame. Counting a carried word as 4 or as 16 more uses in each loop that carries it made nothing faster on the Ryzen, and the nonlinear closure 6% slower, 261 to 265 → 277 to 284 ms, `matmul` 12%, 44.3 to 45.4 → 49.9 to 50.4, and at 16 the relaxation 10%, 53.1 → 58.6. With four registers, the chain walk's position still did not get one: the probe's slot took the register of the tuples' limit, and in the numeric programs a temporary or a base lost its own.
- **On arm64, kept.** There it decides at the margin. Counted as used once more in a loop inside the one that carries it, four rounds alternating on the M3: the dense closure 5.7 to 6.1 → 5.0 to 5.4 ms, same generation 10.6 to 10.9 → 9.5 to 10.1, the call graph 7.2 to 7.6 → 6.7 to 7.1, points-to small 92 to 96 → 85 to 88 (order a) and 121 to 126 → 112 to 116 (order b), points-to large 366 to 372 → 334 to 359 and 464 to 486 → 423 to 452, the sparse closure 4% and the nonlinear closure unchanged; the raw programs within 2%, with the same checks. Bonuses of 4 and 16 uses measured alike. It applies only where `MANY_GPRS` holds, and x86-64 times as before: the nonlinear closure 254 to 259 ms against 254 to 260, `matmul` 44.5 to 44.6 against 44.3, the relaxation 53.0 against 53.0 to 53.2.
- **With the entry above,** against the commit before both, on the M3, three rounds: the sparse closure 94 to 99 → 79 to 87 ms, the dense closure 6.3 to 6.8 → 5.0 to 5.6, the nonlinear closure 147 to 164 → 132 to 138, same generation 11.0 to 11.4 → 9.3 to 9.9, the skewed join 98 to 105 → 86 to 92, the call graph 7.6 to 8.4 → 6.7 to 7.1, points-to small 107 to 109 → 85 to 89 and 136 to 146 → 112 to 116, points-to large 423 to 439 → 345 to 346 and 555 to 572 → 454 to 458.

## Key-preserving fixed points over workers (2026-11-10, Apple M3 Max, against sequential evaluation and compiled Soufflé 2.5 with OpenMP)

`tests/bench/datalog-workers.shen` is a bounded prototype over the existing OS-thread workers. It
checks that every derived body atom has the head's first-column key. Disjoint keys then need no
communication during evaluation: workers replicate input-only relations, partition seeded derived
facts, add a key guard to every rule, and each run the existing evaluator to a fixed point. The union
is the result. Head keys must be input values, propagated keys or literal constants. Unsupported
programs raise; there is no automatic fallback or change to `datalog.run`, its JIT or collector.

The driver, `tests/bench/datalog-workers.py`, compares the existing sparse closure (3,000 facts,
1,388,324 derived paths), dense closure (1,500 facts, 88,208 paths), and skewed join (8,000 facts,
2,208,520 pairs). Soufflé is its release source built with OpenMP and the same 32-bit domain, generated
with `-j auto`, compiled with clang `-O3`, and run at matching thread counts. Both rebuild from
in-memory facts, evaluate and read all relation sizes. No output conversion, file reading, AOT C++
compilation or executable launch is timed. Soufflé's destruction is outside that clock and reported
separately; Shen includes any GC triggered during evaluation. No startup is subtracted.

Warm medians in ms, five shuffled fresh-process runs with three warm rebuilds per count; at 12 and
16, another three paired runs with five rebuilds. Sequential controls were interleaved. This Mac has
12 performance and 4 efficiency cores, so 16 was the upper count. No affinity was set.

| Workload | Engine | 1 | 2 | 4 | 8 | 12 | 16 |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: |
| Sparse closure | Workers | 83.42 | 44.28 | 23.05 | 12.27 | 8.07 | 9.62 |
| | Soufflé | 381.62 | 236.65 | 163.79 | 149.70 | 146.56 | 153.76 |
| Dense closure | Workers | 5.22 | 3.00 | 1.74 | 1.12 | 1.00 | 1.21 |
| | Soufflé | 33.86 | 19.52 | 12.31 | 10.01 | 9.20 | 10.07 |
| Skewed join | Workers | 87.98 | 48.16 | 25.52 | 13.62 | 9.49 | 10.45 |
| | Soufflé | 92.02 | 38.01 | 20.02 | 11.59 | 9.01 | 8.64 |

Sequential Shen medians were 76.77, 5.16 and 89.70 ms: 12 workers give 9.5, 5.2 and 9.5 times their
throughput. Sixteen is slower on all three. Twelve-worker warm ranges were 7.81–9.71, 0.92–1.40 and
7.13–11.93 ms; the skewed join's small difference from Soufflé is not a win. Soufflé's later teardown
costs about 4–6 ms for the sparse closure and skewed join, and 0.1–0.3 ms for the dense closure.

The first reply includes snapshot encoding, scope creation, image loading, program specialization
and JIT compilation, before the final scope join. Medians in ms:

| Workload | Sequential first | 4 workers | 12 workers | 16 workers | Soufflé 12 first |
| --- | ---: | ---: | ---: | ---: | ---: |
| Sparse closure | 84.66 | 34.77 | 28.58 | 35.56 | 148.40 |
| Dense closure | 9.29 | 13.29 | 21.86 | 27.48 | 9.58 |
| Skewed join | 100.25 | 38.73 | 31.28 | 38.37 | 9.55 |

The experiment supports parallel Datalog without a shared mutable heap. It beats Soufflé on these
closures, but does not beat it generally: the skewed join keeps a small warm lead, and worker startup
loses for short one-off runs. Warm runs reuse an image, input and compiled kernels, recomputing the
same fixed point, rather than accepting changing datasets. Only positive scalar programs with one
common key type qualify. Nonlinear rules that change keys, negation, aggregates, records, equivalence
and keyed relations are rejected; there is no general parallel join scheduler. Input encoding also
inherits the value codec's 262,144-node/64-MiB bounds. Replicated inputs and private indexes consume
memory per worker. This stays a benchmark prototype pending an application that fits its restrictions.

Checked: every output tuple of all three full workloads agrees with Soufflé at four workers;
43 small checks against the naive evaluator include recursion, seeded derived facts, duplicates,
empty inputs/partitions, signed integers, symbol/string keys, constants, unsupported rules and 16
workers. Every timed evaluation checks all relation cardinalities. Individual timings, generated
C++ and full result files remain ignored under `build/`.

## Release the previous fixed point before rebuilding (2026-11-10, Apple M3 Max, against the worker prototype above)

The worker kept its last database in `dwp.state` throughout the next `datalog.run`. Rebuilding now
tail-calls a helper with only the schema and facts, then clears the stored database before evaluating.
No local state record keeps the old database reachable. The completed replacement stays available
for tuple retrieval. The serial evaluator and worker runtime are unchanged.

Three alternating before/after runs, five warm rebuilds each, using the same rules, facts, worker
counts and heap limits. Warm medians are ms; peak RSS is the whole process, parent and all workers,
in MiB, the median of three process peaks from macOS `time -l`:

| Workload | Workers | Warm before → after | Peak RSS before → after |
| --- | ---: | ---: | ---: |
| Sparse closure | 1 | 81.24 → 78.89 | 430.1 → 252.6 |
| | 12 | 8.21 → 7.99 | 580.1 → 580.4 |
| Dense closure | 1 | 5.05 → 5.10 | 52.8 → 52.4 |
| | 12 | 0.98 → 0.98 | 144.5 → 145.3 |
| Skewed join | 1 | 86.76 → 81.21 | 527.5 → 415.2 |
| | 12 | 9.52 → 9.56 | 906.1 → 901.6 |

The useful change is lower peak memory for the larger single-worker databases; at 12 workers the
effect is small. All 43 Datalog checks pass, including repeated evaluation, and all measured relation
sizes agree with the earlier Soufflé results. The guide now starts with `parallel.with-map` for
ordinary jobs and documents 16 MiB initial / 64 MiB maximum per child as a starting configuration.
The map example uses it and returns the same sequential and parallel results. The guide renders.
Raw measurements remain ignored under `build/`.

## Opt-in parallel evaluation returning a database (2026-11-10, Apple M3 Max, against sequential evaluation and compiled 32-bit OpenMP Soufflé 2.5)

`lib/datalog-parallel.shen` promotes the checked partition into `datalog.parallel.run Name Facts
Image Workers`. Detection selects the key-preserving scalar subset automatically. Unsupported
programs, a one-worker budget, fewer than two candidate keys and inputs outside the value transport
bounds use `datalog.run` before starting workers. `datalog.parallel.plan` explains structural
eligibility. Worker/image failures propagate after dispatch, with no silent serial retry.

The result is an ordinary parent-owned database. Tuples return in packed chunks; vocabulary maps
translate each worker's symbol/string IDs, the existing full-column index kernel rebuilds insertion
tables, and merge histories retain derivation order above the parent's initial facts. Queries,
explanations, subsequent sequential add/remove and saved images work after the scope joins. The
original evaluator and runtime are unchanged. The older resident-worker benchmark uses thin adapters
over the same backend, rather than a second implementation of partitioning.

The public call includes snapshot preparation, worker image loading and compilation, evaluation,
result transfer, parent index reconstruction and joining. Three shuffled fresh-process campaigns,
three warm parent calls each, with fresh workers on every call; facts are already in memory. Warm
medians in ms, on the same workloads and matching counts as above:

| Workload | Sequential | Public 4 | Public 12 | Public 16 | Soufflé 4 | Soufflé 12 | Soufflé 16 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Sparse closure | 70.15 | 49.42 | 48.24 | 58.87 | 158.81 | 147.28 | 150.94 |
| Dense closure | 5.05 | 14.24 | 25.64 | 33.55 | 12.12 | 9.10 | 9.70 |
| Skewed join | 82.90 | 68.35 | 71.84 | 83.48 | 19.70 | 8.64 | 8.57 |

Whole-call gains are much smaller than resident evaluation gains: 1.45 times sequential throughput
for sparse closure at 12 workers and 1.21 for the skewed join at four. The dense closure loses to
startup and collection. Structural eligibility is not a cost model; choosing parallel evaluation is
explicit, and adding workers need not help. The complete call still beats Soufflé on sparse closure,
but the earlier warm dense-closure win does not survive returning an ordinary database.

Checked: the Datalog suite, 298 parallel checks against the naive evaluator and fixtures, and exact
full-output agreement with Soufflé on all three large workloads at four workers, exercising multiple
transfer packets. Coverage includes seeded facts, multiple derived relations and proofs, mixed
columns, generated strings, vocabulary spanning packets, updates with new keys/values, fallback before
opening an image, worker failures without retries, namespaces, collection and saved databases. The
documented self-image example runs and the guide renders. Individual measurements remain ignored
under `build/`.

## Keep query results partitioned inside a reusable scope (2026-11-10, Apple M3 Max, against the API above)

The breakdown identified parent hash-table reconstruction as the largest steady-state cost. At 12
workers, sparse closure took 8.0 ms evaluating and 12.5 collecting, including 9.4 rebuilding tables;
the skewed join took 9.0 evaluating and 28.9 collecting, including 24.7 rebuilding. Tuple transfer
alone was 0.7 and 1.9 ms. A one-shot call also paid VM/image startup, first-call compilation and join.
These are direct stage timers in an instrumented library copy, three processes per case/count.

A smaller union-table builder omitted unused key chains and duplicate comparisons. Rejected:
three alternating runs of the skewed join at 12 workers gave 28.47 → 28.90 ms collection and
37.68 → 38.74 ms total steady work. The extra kernel did not earn its complexity and is not kept.

`datalog.parallel.with-db` instead keeps the evaluated database in workers and returns only requested
answers. A callback can reuse counts, membership, queries and indexes. Explicit materialization
consumes the view and returns the normal database. Scope exit and errors invalidate escaped views;
serial fallback uses the same interface. The existing `run` still materializes normally.

Before/after workflow: evaluate, count and answer eight fixed-root queries, checking complete sorted
answers against serial execution. Before returns a local database first; after uses the scoped view.
Three alternating fresh processes, with three steady work samples each. Facts are already in memory.
End-to-end includes worker startup, first evaluation, answers and join. Work time is measured directly
after warm-up in an existing scope, including a fresh fixed-point rebuild and the same queries; it
excludes image/JIT startup and joining, and is not merely a lookup of cached answers. Wall-clock ms:

| Workload | Workers | End-to-end before → after | Work before → after |
| --- | ---: | ---: | ---: |
| Sparse closure | 4 | 59.25 → 44.52 | 37.22 → 25.55 |
| | 12 | 55.12 → 42.63 | 23.58 → 12.01 |
| | 16 | 66.66 → 54.33 | 25.64 → 13.72 |
| Dense closure | 4 | 17.12 → 16.56 | 3.29 → 2.84 |
| | 12 | 29.12 → 29.72 | 2.94 → 3.21 |
| | 16 | 38.07 → 38.65 | 3.27 → 4.03 |
| Skewed join | 4 | 86.38 → 50.96 | 56.86 → 27.63 |
| | 12 | 87.86 → 51.56 | 45.64 → 14.91 |
| | 16 | 99.28 → 63.46 | 44.49 → 17.15 |

Avoiding collection helps large results when consumers need only selected answers. It does not make
short jobs profitable or accelerate explicit full materialization. Twelve workers give the best
steady work times on the larger cases; four can be as good for a single call. The 330 targeted checks
pass, including repeated queries, no duplicate input-only rows, owned answers after join, view closure,
materialization, fallback and sticky worker errors. Raw profiles and measurements stay under `build/`.

## Batch scoped queries in one dispatch (2026-11-10, Apple M3 Max, against separate scoped queries)

`datalog.parallel.match-many` sends several patterns in one request. Each worker uses the existing
query operation; the parent combines answers in pattern order. Input-only relations still come from
one worker. The single-query API is unchanged. A batch accepts at most 4,096 patterns and shares the
existing 1 MiB request/reply budget per child, without paging or automatic retries.

The same evaluate/count/eight-query workflow as above, now comparing eight dispatches with one.
Three alternating fresh-process campaigns, three warmed fresh evaluations each; all complete sorted
answers checked against sequential execution outside the timer. Facts are already in memory.
End-to-end includes startup, first evaluation, queries and join; work excludes image/JIT startup and
join, but includes rebuilding the fixed point and answering all eight queries. Medians in ms:

| Workload | Workers | End-to-end separate → batch | Work separate → batch | Earlier Soufflé evaluation only |
| --- | ---: | ---: | ---: | ---: |
| Sparse closure | 4 | 45.90 → 45.86 | 26.84 → 26.46 | 158.81 |
| | 12 | 42.96 → 42.12 | 12.05 → 10.57 | 147.28 |
| | 16 | 54.26 → 52.63 | 13.98 → 11.56 | 150.94 |
| Dense closure | 4 | 17.12 → 16.95 | 2.95 → 2.56 | 12.12 |
| | 12 | 30.38 → 29.70 | 3.24 → 1.87 | 9.10 |
| | 16 | 39.94 → 37.60 | 4.13 → 2.14 | 9.70 |
| Skewed join | 4 | 51.67 → 51.33 | 28.03 → 28.06 | 19.70 |
| | 12 | 53.05 → 52.81 | 15.03 → 14.03 | 8.64 |
| | 16 | 65.60 → 61.37 | 17.33 → 14.60 | 8.57 |

The Soufflé column reuses the compiled 32-bit OpenMP 2.5 measurements from the public-API comparison
above, at matching thread counts. It times evaluation and cardinalities, excluding these eight
queries, startup and destruction: it is context, not an identical workflow comparison. Shen's work
including queries is faster on both closures and slower on the skewed join; its cold dense closure
still loses to Soufflé's evaluation alone.

Kept as a small optional operation: at 12 workers, work falls 12% on sparse closure, 42% on dense
closure and 7% on the skewed join. End-to-end gains are smaller, and four-worker large cases barely
change. Twelve workers remain faster than sixteen on this 12-performance/4-efficiency-core Mac.
All 335 focused checks pass, including batch order, empty answers, input-only uniqueness, sequential
fallback and view lifetime. Raw measurements and images remain ignored under `build/`.

## Simplify worker setup and skip non-owning query shards (2026-11-10, Apple M3 Max, against the scoped batching API above)

Public evaluation and resident benchmarks share snapshot preparation and scope construction. Tuple
collection uses the existing chunk fold, and the forwarding-only benchmark adapter is removed.
Workers retain the existing ownership dictionary and reject bound-key queries and membership checks
on non-owning shards. Unbound keys search all shards; input-only relations still return once.

Same evaluate/count/eight-query workflow, three interleaved fresh-process campaigns and three warm
rebuilds each, checking complete answers outside the timer. The timing boundaries are:

- **Shen full scope call:** from immediately before `with-db` until it returns after joining its
  workers. Includes snapshot preparation, OS-thread creation, worker image loading, first JIT
  compilation/evaluation, count, eight queries, answer transfer/sorting and worker teardown. Excludes
  parent executable launch, parent library loading and fact generation, which precede the clock.
- **Shen warm work:** fresh database evaluation, count and the same eight queries, including answer
  transfer/sorting and query-index construction, inside initialized workers with warmed code.
  Excludes worker/image/JIT startup and scope teardown. GC triggered inside either Shen timer counts.
- **Soufflé warm database build/evaluation:** the harness clock starts before constructing a fresh
  program/database, then inserts the in-memory facts, runs the rules and reads all relation counts.
  Includes OpenMP dispatch and synchronization inside that run. Excludes executable launch, input
  file parsing, AOT C++ compilation, the eight queries and database destruction. These are `SAMPLE`
  medians after the first run, so first-run OpenMP initialization is excluded. Destruction is timed
  separately by the harness, outside the numbers below.

All three clocks run inside already-started processes. None is command launch-to-exit time. Medians
in ms; the Soufflé column has a different query and lifetime boundary from both Shen columns:

| Workload | Workers | Shen full scope call before → after | Shen warm work before → after | Soufflé warm DB build + evaluation/counts |
| --- | ---: | ---: | ---: | ---: |
| Sparse closure | 4 | 45.92 → 45.72 | 26.33 → 26.02 | 163.56 |
| | 12 | 42.08 → 41.30 | 10.66 → 10.19 | 147.07 |
| | 16 | 52.90 → 51.46 | 11.96 → 10.75 | 155.78 |
| Dense closure | 4 | 16.89 → 17.15 | 2.59 → 2.56 | 12.22 |
| | 12 | 31.13 → 30.38 | 1.91 → 1.86 | 9.31 |
| | 16 | 39.42 → 39.03 | 2.09 → 2.08 | 10.06 |
| Skewed join | 4 | 51.72 → 50.63 | 27.61 → 28.75 | 20.31 |
| | 12 | 52.49 → 50.83 | 14.08 → 13.14 | 9.05 |
| | 16 | 64.43 → 60.48 | 14.89 → 12.98 | 8.77 |

At 12 workers, large-case work falls 4–7%; dense closure barely changes. The four-worker skewed join
was checked alone in two more alternating processes, five samples each: 26.38 → 26.60 ms, and with
unrelated code compiled first in each worker, 26.21 → 26.92 ms. No four-worker work-time gain is
claimed. The larger gains at 16 workers do not establish a scaling win over 12.

Soufflé values reuse a separate three-campaign diagnostic run of the existing compiled 32-bit
OpenMP 2.5 programs at matching thread counts, five warm samples per campaign. The clock is in
`tests/bench/datalog-workers.cpp`; Shen's workflow clocks are in `tests/bench/datalog-scope.shen`.
No matching Soufflé eight-query workflow or command launch-to-exit measurement was taken.
Separately timed Soufflé database destruction at 12 threads took 5.21 ms for sparse closure, 0.21 ms
for dense closure and 4.64 ms for the skewed join (warm medians); these are not included in the table.
The 340 focused checks and 43 resident checks pass, including unbound, string and absent keys,
repeated evaluation, and multi-chunk tuple collection. Generated measurements remain under `build/`.

## Match evaluation, eight queries and complete cleanup (2026-11-10, Apple M3 Max, Shen workers against compiled 32-bit OpenMP Soufflé 2.5)

Both engines now evaluate the full program, count every original relation, answer the same eight
fixed-root queries, return and sort their two-column tuples, and release the database and answers.
The roots are 0, 1, 2, 7, 31, 127, 255 and 511; the queried relation is `path` for the closures and
`two` for the skewed join. Soufflé compiles eight indexed query rules alongside the original program;
the original output relations remain live, so all original tuples are still derived. Both receive
the same facts, including duplicates. Original counts match previously verified complete outputs;
every query tuple agrees with an independent Python graph calculation.

The clocks have these explicit boundaries:

- **Startup:** fresh executable launch through the readiness timestamp, after facts are in memory
  and all worker threads are initialized. Shen includes parent/image loading, input snapshot and
  worker specialization; Soufflé includes input parsing and OpenMP team initialization. No evaluation
  or query warm-up is counted as startup. Building the saved image or compiling C++ is excluded.
- **Work:** fresh database construction/input insertion, evaluation, original relation counts,
  all eight queries, result transfer/sorting, database/answer cleanup, and final runtime/process
  shutdown. Shen drops the databases and explicitly collects child and parent heaps; Soufflé destroys
  its database and result vectors. Both then terminate. Final shutdown includes Shen's worker join
  and VM destruction, or Soufflé's OpenMP/runtime teardown, observed through process exit.
- **First / warm:** first is a one-job fresh process, including first-use JIT compilation in Shen.
  Warm is a fresh rebuild after one first run and two warmed runs, followed by complete shutdown.
  Startup is reported from the one-job processes. Each entry is a median of three fresh-process
  repetitions. Compute, data cleanup and final shutdown are directly timed and summed; startup is
  never estimated by subtraction. Validation output is outside the compute/data-cleanup clocks.

All values are wall-clock ms. In each work cell, the first number is **first run**, the second
**warmed run**. Both include complete cleanup; neither includes startup:

| Workload | Threads | Shen startup | Soufflé startup | Shen work: first / warm | Soufflé work: first / warm |
| --- | ---: | ---: | ---: | ---: | ---: |
| Sparse closure | 4 | 13.99 | 4.32 | 47.29 / 32.37 | 167.95 / 168.19 |
| | 12 | 17.71 | 4.47 | 36.60 / 23.02 | 150.71 / 153.63 |
| | 16 | 20.38 | 4.41 | 44.10 / 27.32 | 157.51 / 164.58 |
| Dense closure | 4 | 12.97 | 4.04 | 16.43 / 8.31 | 13.25 / 13.09 |
| | 12 | 17.01 | 3.88 | 25.42 / 12.92 | 10.67 / 11.15 |
| | 16 | 20.25 | 3.97 | 32.57 / 17.34 | 12.04 / 12.18 |
| Skewed join | 4 | 18.35 | 4.94 | 51.03 / 35.81 | 26.96 / 25.02 |
| | 12 | 22.57 | 5.13 | 43.34 / 25.77 | 16.42 / 15.56 |
| | 16 | 25.38 | 5.28 | 54.23 / 33.26 | 16.44 / 16.16 |

Shen wins sparse closure including startup and cleanup. On dense closure, Shen wins warmed work at
four threads, but loses the first call and the larger thread counts. Soufflé wins the skewed join
when complete shutdown is included. At 12 threads, before final runtime shutdown, warmed skewed-join
evaluation/queries/data cleanup alone takes 12.82 ms in Shen and 14.30 ms in Soufflé; final shutdown
adds medians of 13.05 and 1.17 ms respectively. The cheap retained-runtime figure is therefore not
the cost of completing a structured scope. Twelve threads is the useful upper count on the larger
Shen cases; sixteen loses. Benchmark-only harnesses, generated programs and raw measurements remain
ignored under `build/`; production code is unchanged.

## Release worker native code without allocator contention (2026-11-10, Apple M3 Max, before/after on rebased main)

Rebased `workers` onto current `main` before building either side. Shutdown was spending time freeing
roughly 500 compiled functions per worker. In one instrumented 12-worker join, native-code release
occupied 1.7–6.7 ms per worker: SLJIT takes its process-wide executable-allocator mutex for each free.
The scope now keeps its existing mutex through native-code release, then unlocks before destroying
that VM's heap. This avoids competing on every function free, while heap cleanup stays parallel.
No lock is added to guest execution, collection or compilation. The runtime change is seven lines.

The same matched evaluation/count/eight-query workflow and complete-cleanup boundaries as above.
Three interleaved fresh-process repetitions per variant/count; every answer agrees with the graph
oracle and all original counts match the verified fixtures. Warm work includes the final warmed
rebuild, all queries, database/answer cleanup and complete runtime/process shutdown. Startup is
excluded from work. Wall-clock medians in ms; Soufflé was rerun in the same campaign:

| Workload | Threads | Shutdown before → after | Warm work before → after | Soufflé warm work |
| --- | ---: | ---: | ---: | ---: |
| Sparse closure | 4 | 7.10 → 6.65 | 34.91 → 34.92 | 181.72 |
|  | 12 | 12.09 → 8.46 | 26.14 → 21.90 | 149.92 |
|  | 16 | 14.94 → 11.01 | 30.23 → 24.90 | 160.43 |
| Dense closure | 4 | 3.70 → 3.01 | 9.55 → 8.73 | 14.07 |
|  | 12 | 8.85 → 5.45 | 13.88 → 10.23 | 11.50 |
|  | 16 | 10.97 → 6.39 | 17.32 → 13.09 | 12.94 |
| Skewed join | 4 | 9.61 → 10.22 | 38.25 → 38.69 | 25.46 |
|  | 12 | 13.36 → 13.56 | 26.72 → 27.66 | 15.90 |
|  | 16 | 19.55 → 15.86 | 38.15 → 32.57 | 16.74 |

Startup and first work are separate below. First work includes initial JIT compilation in Shen,
evaluation/counts/eight queries and complete cleanup in a one-job process. Executable/image builds
and validation printing are excluded in both engines:

| Workload | Threads | Startup before → after | First work before → after | Soufflé startup | Soufflé first work |
| --- | ---: | ---: | ---: | ---: | ---: |
| Sparse closure | 4 | 13.59 → 14.18 | 46.24 → 46.45 | 3.79 | 168.73 |
|  | 12 | 18.35 → 18.85 | 35.57 → 33.59 | 4.45 | 153.18 |
|  | 16 | 21.88 → 22.18 | 44.45 → 40.00 | 4.72 | 160.85 |
| Dense closure | 4 | 13.46 → 12.89 | 17.16 → 16.11 | 4.01 | 13.30 |
|  | 12 | 17.17 → 17.48 | 24.18 → 22.74 | 4.03 | 10.91 |
|  | 16 | 20.90 → 20.03 | 31.98 → 28.83 | 3.99 | 12.00 |
| Skewed join | 4 | 18.67 → 19.45 | 52.70 → 51.71 | 5.35 | 27.33 |
|  | 12 | 23.47 → 23.45 | 43.22 → 40.60 | 5.03 | 16.38 |
|  | 16 | 26.35 → 26.28 | 53.75 → 49.27 | 5.40 | 16.55 |

At 12 workers, closure shutdown falls 30–38% and whole warm work 16–26%. The 12-worker skewed join
has no shutdown gain and warm work is 4% slower in this campaign; at 16 its work improves 15%.
Heap mappings and buffer release remain significant costs, so this is not a general elimination
of scope teardown. Moving all destruction to the joining thread was rejected: 12-worker skewed-join
work regressed 26.72 → 31.07 ms. A smaller virtual reservation saved less than 1 ms in one probe and
would change heap-growth policy; it was not kept.

`make test-core test-libs` passes, including worker failures/lifetimes, 8,777 Datalog checks and 340
parallel Datalog checks. A bounded correctness review found no lock-order or lifetime blocker in
the retained change. Temporary instrumentation and all benchmark artifacts remain under ignored
`build/`; no allocator, heap-policy or API redesign is included.

## Close worker review gaps (2026-11-10, Apple M3 Max)

The copied-value datatype had reversible bare-variable rules: typed code could turn a string into
`number` through `parallel.value`. Introductions are now one-way, with checked scalar/list accessors
and six refused-type cases. The codec uses a normally bootstrapped, JIT-inlined `fixnum?` predicate
rather than depending on arithmetic allocating a fresh real. Byte-scope and value-map libraries use
namespaces and the existing native tagged-record predicate.

Datalog decodes the shared snapshot directly, eliminating the temporary managed copy in every child;
decoded facts and indexes remain private. Planning returns explicit refusals and is performed once.
Bounded encoding preflight distinguishes transport limits from unexpected errors, which propagate.
This preflight adds a size traversal during setup; ordinary encoding remains unchanged. Vocabulary
pages track independent worker cursors and encoded bytes, fixing materialization of 130 distinct
10 KiB strings. Query and metadata replies use each worker's share of the 64 MiB aggregate budget.
A single vocabulary value must fit that share. Materialization takes its hash mask from the completed
index. View cleanup uses `finally`, retaining shared-descriptor revocation for copied views.

Runtime cleanup removes the duplicate isolation flag, shares the C stack-size constant and drops a
result root across allocation-free shutdown. Whole-file reads remain self-contained and allowed;
stream creation is refused. Cancellation polling reads atomic flags rather than taking the scope
mutex for every mapped job; all flag writes are atomic. Small-job measurements keep the surrounding
value library identical on both sides: three alternating fresh processes, 100 warmed batches of
1,024 identity jobs, startup and scope teardown outside the timer. Median ms per complete batch:

| Workers | Mutex polling | Atomic polling |
| --- | ---: | ---: |
| 4 | 0.113 | 0.100 |
| 12 | 0.333 | 0.247 |
| 16 | 0.415 | 0.320 |

Kept: reply budgets, ordinals and count validation, shared-view lifetime checks, stream-alias guards,
and live-worker diagnostics. The strict resident helper still measures one actual worker, while the
public one-worker budget deliberately uses sequential fallback. No new heap-options API was added;
per-worker defaults, total-memory implications and reply limits are documented explicitly.

Validation: core/library suites, focused parallel and Datalog regressions, six refused-type cases,
independent codec fixtures, namespace clients and primitive differential checks. The differential
run completed 20,884,309 checks; its 107 saved compiled/C output pairs were also normalized and
compared under the C locale after the host locale rejected binary text. Generated hashes and the
guide are updated. Benchmark results and temporary reproducers remain ignored under `build/`.

## Simplify bounded worker encoding (2026-11-10, Apple M3 Max)

A second review found no new correctness issue, but the transport preflight duplicated the encoder's
value walk and string conversions. `try-encode` now runs the encoder once and treats only its four
explicit byte/node/depth limit errors as a refusal; other errors still propagate. A refused large
input can now allocate a partial packet, bounded by the codec limit. This keeps the exceptional
path simple. `encoded-size` remains a convenience over that same encoder. Vocabulary paging instead
computes scalar sizes directly, without per-value codec state. The byte-character cache warm-up is
gone, and the one remaining string bounds probe catches only the expected out-of-range error.

The `fixnum?` declaration belongs to the default port image. Its lowerer arity entry remains necessary
for compilation, and bootstrap registration supplies runtime arity and first-class calls; these are
different uses. The registration chain uses the ordinary nesting. `mmap.create` and SQLite use the
primitive in place of their local predicates. Bit operations already refused integral reals, so this
preserves SQLite's INTEGER/REAL binding policy; a storage-class check passes with both predicates.
Comments identify the string probe's dependency on runtime error wording and the full encoding cost
of `encoded-size`. Tuple page sizes and fixed worker heap defaults remain unchanged. No throughput
claim or new benchmark campaign is included.

Validation: the core suite, parallel library and independent codec fixtures, Datalog and its
application checks. This includes 138 map checks, six refused-type cases, 68 codec fixtures, and
349 parallel Datalog checks. Generated hashes are updated; temporary files stay under `build/`.

## Worker lifetime and smaller key chunks (2026-11-10, Apple M3 Max)

Tried the proposed lifetime and scheduling alternatives in bounded, benchmark-only variants.
Fresh-process timings use three shuffled repetitions at 4, 12 and 16 threads; original relation
counts and all eight sorted query answers agree with the independent graph oracle in every run.
No runtime, library, heap-policy or scheduler change was retained.

The matched driver above forced a final GC immediately before destroying the VMs. Ordinary worker
scope exit does not do this. Retaining GC between rebuilds but letting VM destruction and process
exit reclaim the final database/answers avoids that redundant pass. This is a measurement correction,
not a runtime speed-up; no heap, native-code free, join or process shutdown is skipped. In a fresh
matched campaign, warmed ms including complete disposal, excluding startup:

| Workload | Threads | Shen | Souffle |
| --- | ---: | ---: | ---: |
| Sparse closure | 4 / 12 / 16 | 29.53 / 17.01 / 18.81 | 167.27 / 150.46 / 160.87 |
| Dense closure | 4 / 12 / 16 | 4.47 / 6.44 / 8.81 | 13.52 / 11.18 / 12.79 |
| Skewed join | 4 / 12 / 16 | 32.41 / 19.34 / 22.78 | 26.15 / 16.08 / 16.43 |

At 12 threads, skewed-join evaluation/counts/eight queries take 9.61 ms in Shen and 10.10 in Souffle.
Shen's final disposal/shutdown takes 9.69 ms; Souffle's data cleanup takes 4.78 and its final shutdown
1.21 ms. These are independent medians, so components need not sum exactly to total medians. Startup
is measured separately, and saved-image/C++ construction is excluded. At four threads Shen's actual
evaluation is also slower, 24.28 against 20.59 ms; the overall gap is not exclusively teardown there.

- **Reuse works.** Four skewed-join evaluations with the same facts, counts and queries, retaining the
  diagnostic cleanup hooks, take 236.32 / 232.72 / 289.83 ms in four separate scopes at 4 / 12 / 16
  workers, versus 157.32 / 105.09 / 120.70 in one scope. These sum directly timed startup, work,
  cleanup and joins, excluding validation printing. At 12, work excluding startup is 158.84 versus
  80.16 ms for the four jobs. Existing structured callbacks and Datalog views already retain workers
  for repeated queries; no general worker pool or new public rebuild API was added.
- **Keep code release serialized.** In the first campaign, parallel native-code release changed
  skewed-join whole warm work from 24.06 to 25.95 ms at 12 and 28.38 to 33.53 at 16. Heap destruction
  was already parallel. One diagnostic 12-worker run spent mostly 0.11-0.43 ms per worker freeing
  native code, with one 4.24 ms outlier; VM destruction took 0.71-4.87 ms, overlapping other workers.
- **Do not add an exit-only leak mode.** Skipping VM frees until process exit changed those control
  totals to 23.66 / 27.73 ms. In a second campaign, skipping both JIT and VM frees changed controls
  of 23.45 / 28.71 to 22.30 / 25.40 at 12 / 16. Exit still reclaims the memory: shutdown remains
  9.31 / 10.67 ms. This diagnostic cannot implement ordinary scopes, which must release resources
  before returning; the modest gains do not justify another lifetime contract.
- **Smaller chunks do not pay here.** Four chunks per worker use the same key rule and replicated
  input relations. Workers take one initial chunk, then claim another through a benchmark-only atomic
  counter. Static small chunks provide a control. At 16 workers on skewed join, evaluation/queries
  take 9.97 ms currently, 13.50 with static chunks and 11.73 dynamically; complete warm work takes
  28.61, 29.39 and 30.13 ms. Dynamic claiming helps relative to static small chunks, but extra shard
  setup, indexing and query work outweigh it. At 12, dynamic evaluation rises from 9.43 to 11.39 ms.
  No CPU-affinity measurement was made; slower-core placement remains a hypothesis, not a conclusion.

Raw outputs, the small native claim adapter, instrumented runtimes and reports remain ignored under
`build/`. Timings from different campaigns are identified above; no code gain is claimed from merely
removing a diagnostic GC. All normal core/library checks passed before these source-identical trials.

## Joins in isolates, for programs that do not run in parts (2026-11-13, Apple M3 Max with 16 cores, against `datalog.run` and the Soufflé 2.5 timings above)

Runs in parts need every rule to keep its key, so a nonlinear closure, same generation or points-to ran whole,
which left Soufflé's parallel runs ahead on them. `datalog.run-parallel` now runs such a program's joins in its
isolates, when it has a recursive rule and only relations of symbols, strings and integers, with no equivalence,
relation of one tuple a key or rule that makes a string, as interned values must agree; `datalog.partition` gives
`[joins Reason]` for it. About 230 lines of code.

- **How:** each of N isolates holds the whole database and runs every component, as `datalog.run` does. A
  variant's plan, made again in the builder, reads only the new tuples an isolate owns: its outer loop, which reads
  them, tests a hash of some of their columns, inline. After each round an isolate sends the tuples it derived,
  each relation's as bytes, to every other, on a channel for each pair, and adds theirs with a native loop; all then
  have the same tuples, if in another order, so they choose the same plans and stop together. The first sends its
  database back, with every isolate's derivations in rounds added, so the result has the tuples and rounds of
  `datalog.run`, and answers `add`, `remove`, `explain` and `stats` too. Its derivations differ by a few: a plan
  whose relation grows derives its outer tuple's again, and each isolate grows at other times.
- **Own by the next lookup's key, not the whole tuple.** With a hash of every column, derivations divided exactly
  (points-to order a, on other facts than below: 11.4 million in one isolate, 5.7 in each of two, 2.85 in each of four), but each took longer:
  22 ns in one isolate, 29 in two, 38 in four and 48 in eight, as each isolate read every key's tuples. Whole runs
  side by side cost 1.10 times at two and 1.38 at eight, so contention was not most of it. Owning by the columns
  the following lookup reads gives an isolate a key's tuples, and only its keys' part of the other relations: on
  those facts, an isolate's compute at 8 went 110 → 81 ms, and at 12 103 → 56, and the whole call at 8 193 → 160.
- **Adding what others derived, natively.** A KL loop calling the insert kernel took 85 of an isolate's 225 ms on
  points-to at 8; a kernel looping over the bytes, as the insert kernel does one tuple, takes 49. It reads each
  column from the bytes where it is used: read into registers first, as it was at first, a relation of 7 columns
  or more needed more than the 16 word registers a kernel has, and every run of a program with one raised. Points-to
  order c at 8 is the same either way, medians of six alternating runs 146 and 148 ms.
- **Times** on the facts of `make bench-datalog-souffle`, whose `PARALLEL=N` now adds a column, best of three
  after a run, ms; every result the same as `datalog.run`'s. Soufflé's are its 12 threads from "Against Soufflé"
  above, on the same facts, dated and on a machine then loaded 3 to 4:

  | Joins | `datalog.run` | 2 | 4 | 8 | 12 | Soufflé, 12 threads |
  | --- | --- | --- | --- | --- | --- | --- |
  | Nonlinear closure | 130.9 | 74.2 | 44.9 | 30.6 | 26.8 | 62 |
  | Points-to large, order a | 320.3 | 234.5 | 177.4 | 146.9 | 149.3 | 1,491 |
  | Points-to large, order b | 409.3 | 266.6 | 195.8 | 155.3 | 152.0 | over 100 s on one |
  | Points-to large, order c | 316.4 | 235.2 | 177.6 | 146.3 | 144.6 | 168 |
  | Points-to small, order c | 83.7 | 64.0 | 44.5 | 38.5 | 36.0 | 40.5 |
  | Same generation | 9.1 | 7.8 | 7.6 | 8.7 | 11.7 | 9.2 |
  | The call graph | 6.6 | 8.5 | 9.9 | 15.3 | 24.1 | 29.2 |
  | Mutual recursion | 0.2 | 1.0 | 1.7 | 3.7 | 6.9 | |

  The nonlinear closure is 4.9 times faster at 12, and points-to 2.2 to 2.7, so both are ahead of Soufflé's 12
  threads. Same generation gains little, and the call graph, which keeps 126,304 of 282,967 derivations over 49
  rounds, and mutual recursion lose, more with more isolates: each round is a send to and a receive from every
  other. Starting the isolates is not it: the call graph with no facts takes 0.1, 0.4 and 0.7 ms at 2, 4 and 8.

- **Left:** every isolate adds every new tuple, and the isolates' parts overlap, 1.58 times the distinct tuples on
  points-to; at 8 that was about 49 of 160 ms. Sending each derived tuple first to the isolate that owns it, which
  adds it once and sends on the new ones, would add each about once, for a second exchange each round. What is not
  recursive runs in every isolate.
- **Checks:** joins against `datalog.run` in 2, 3, 6 and 8 isolates, with the same rounds and plans, and
  derivations to within 1%; two components with negation between them, of symbols and strings; mutual recursion;
  tuples of 8 columns, with a variant that hashes them all;
  `add`, `remove` and `explain` on the result; an error raised in the isolates, as `datalog.run` raises it; and 100
  generated programs, 35 of which ran their joins in isolates, once a declared record type that no relation uses
  no longer kept a program from them.

## Joins only where they pay, and routing new tuples to owners rejected (2026-11-13, Apple M3 Max, against the joins above)

- **Rejected: adding each new tuple once.** Isolates derive the same tuple in the same round, 1.58 times the
  distinct ones on points-to, and each adds every copy it receives. Tried: each isolate sends each tuple it derived
  only to the isolate that owns it, by a hash of all its columns, after a native pass that lays its new tuples out by
  owner; each owner adds them and sends every other the new ones it owns, so each isolate adds each tuple about once.
  It should have saved about 12 of points-to's 160 ms at 8, but the second exchange each round, another wait for the
  slowest isolate, and the splitting cost more. Best of five, ms at 4 / 8 / 12, before and after, two rounds that
  agreed: the nonlinear closure 44.6 / 28.8 / 25.2 → 49.8 / 34.1 / 30.3, points-to order c 246.5 / 194.1 / 189.3 →
  294.8 / 228.5 / 222.5, the call graph 9.6 / 16.4 / 24.5 → 11.2 / 20.4 / 38.0, same generation even.
- **Done: joins only where the last run says they pay.** Every isolate adds every new tuple, and each round's
  exchange costs more with each isolate, so what decides is derivations per tuple kept and derivations per round.
  `datalog.run` and joined runs record, for a run on facts, its rounds and the derivations and new tuples of its
  recursive rounds, which are all that joins share out (counting every derivation at first made a heavy
  non-recursive rule look like joins would pay, as a review found); `run-parallel` runs joins only if
  derivations were four times the tuples kept, in as many isolates as get 50,000 derivations a round each, at most
  N, and otherwise runs the program whole; with no run to go by, N.
  The recursive rounds' counts, on facts from the benchmarks' generators: the nonlinear closure 26.4 million
  derivations for 87,314 tuples in 4 rounds; points-to order c 24.7 million for 1.14 million in 26; same generation
  1.0 million for 45,440 in 4, which gets 5 isolates; the call graph 279,225 for 121,862 in 49 and mutual recursion
  36 for 31 in 16, which run whole. About 40 lines.
- **On `make bench-datalog-souffle`'s facts,** best of three after a run, ms, `datalog.run` then 8 and 12
  isolates, every result the same: same generation 9.4, 7.6, 7.2 (5 isolates; 8.7 and 11.7 before, in 8 and
  12), the call graph 6.7, 6.9, 6.9 (whole; 15.3 and 24.1 before), mutual recursion 0.2 (whole; 3.7 and 6.9);
  the nonlinear closure 131.7, 30.8, 27.8 and points-to order c 331.6, 146.9, 148.7, as before. So no program
  there is slower in isolates than whole, and same generation is now ahead of Soufflé's 12 threads too (9.2, dated
  above).
- **Checks:** the count against set counts (none where derivations are short of four times the tuples kept, as many
  as take 50,000 a round, at most N, none below 2, N with none to go by), that a run on no facts records nothing, and
  that a right-linear closure over a line runs whole; the joins tests call the joined run directly, as
  `run-parallel` now runs small programs whole.

## Preparing closed executables (2026-12-12, macOS arm64)

The isolate preparation pass already makes a plan for every rule without assuming any input sizes.
A closed executable can keep these plans and the closures for each tuple shape. It cannot use the
isolate's fallback of looking up a generated name. Only an isolate installs that lookup, and only the
builder constructs kernel bodies on a cache miss. A custom lattice join is saved as a closure too.

With the same runtime and preparation hooks, regular and closed builds measured 3,627,432 and 1,001,288
bytes for depends and 4,973,240 and 1,240,096 bytes for source-deps, excluding the filesystem adapter.
Both depends builds passed the fixture and kernel checks. Closed depends reads source without evaluating
it, so macro expansion and namespace resolution still require a regular build. Both source-deps builds
gave the same records on the fixture. The closed build also passed the graph and batch checks.

## Keeping generated forms out of execution caches (2026-12-13, macOS arm64)

The initial closed image report attributed 230,576 bytes in depends and 365,792 bytes in
source-deps to the compiled plans. Each entry held its closure, function name and generated source.
Only the closure is needed to execute a plan. A separate property now holds names and forms for
`datalog.code` and shared snapshots. The closed builder can omit that property by ordinary reachability.
The snapshot format is unchanged. Restoring a shared program populates both dictionaries.

| Closed executable | Before (bytes) | After (bytes) | Saved (bytes) |
| --- | ---: | ---: | ---: |
| depends | 1,074,096 | 869,936 | 204,160 |
| source-deps | 1,240,320 | 918,736 | 321,584 |

The same 424,312-byte runtime is included in each size. The shared filesystem adapter is excluded.
The images alone shrank by 31% and 39%. Regular builds keep both dictionaries. In a separate comparison
using the same explicit module path for both revisions, those executables grew by 2,232 and 2,560 bytes.
The closed tests compare execution with inspection, including the properties retained in each image.
The isolate test compares the generated forms before and after sharing.

## Prepared plans and adaptive joins (2026-12-13, macOS arm64)

`make bench-datalog-closed` prepares each program on empty input for both builds. The regular build
can compile new join orders as it learns sizes. The closed build chooses among prepared plans.
Each process generates the same facts from a fixed seed and times only `datalog.run`. After timing,
the driver compares every sorted row of the output relation. All five comparisons passed.

The table gives median milliseconds from five runs following the first run in one local comparison.

| Workload | Rows | Regular | Closed |
| --- | ---: | ---: | ---: |
| Chain A | 2,449 | 4.1 | 4.3 |
| Chain B | 2,449 | 3.8 | 6.0 |
| Points-to small B | 75,267 | 111.0 | 112.5 |
| Points-to small C | 75,267 | 87.7 | 83.4 |
| Points-to large B | 177,585 | 425.0 | 444.5 |

The chains differ in the written order of the joins. A puts the three-row relation first, B puts
it third. The difference between orders was larger in the closed build in both runs of this comparison.
This measures the trade-off between build modes. It does not isolate the cost of storing generated forms.

## Planning chains without sizes (2026-12-13, macOS arm64)

In chain B the initial fixed plan joined big1 (19,947 rows) and big2 (19,941) before looking up
small (3). The adaptive plan scanned small first. The new fixed plan joins big2 with small before
extending to big1 and big3. Both variables of an interior atom occur in other atoms. The scheduler
uses this as a tie breaker for simple binary joins and leaves the source rule intact for proofs.
Incremental additions use the same scheduled order for the whole-rule fallback.

The empty run already prepares the first rules. Preparing a second whole plan is only necessary
for recursive rules. Keeping kernel installation marks and query finders separate from execution
closures lets closed builds omit unused entries, even when the chosen order needs a second index
direction. Against the previous build, the chain B executable went from 564,680 to 563,816 bytes,
depends from 869,936 to 869,576 and source-deps from 918,736 to 916,840.

Ten alternating runs per build, each with eleven warm evaluations after the first, gave these
medians of the warm medians. Every sorted row matched across builds.

| Tiny input | Previous closed | New closed | Regular |
| --- | ---: | ---: | ---: |
| Interior, 2,449 output rows | 5.15 ms | 3.40 ms | 3.50 ms |
| First endpoint, 2,500 output rows | 3.60 ms | 4.55 ms | 3.60 ms |

The second case is now in `make bench-datalog-closed` as chain-leaf. The heuristic cannot infer which
relation is small from the rule alone. A builder run with one row at the endpoint and two in each
other relation before preparation brought that case to 3.50 ms, adding 2,816 bytes for the extra plan.
Neither example app needs that extra plan.

## Probing both sides of a chain before walking matches (2026-12-13, macOS arm64)

In chain B the fixed plan scans `big2(B,C)`, looks up `small(C,D)`, then looks up
`big1(A,B)` for every D. All those lookups use the same B. When big1 has only three
rows, almost every one misses. The native kernel now probes big1 once per matching
big2 row, before walking any D. A miss on either side skips both walks. On a hit it
restarts the inner walk at the saved head for each D, keeping the original tuple order.

Saving the head took the kernel over its 16 word registers. The output insertion now
loads the tuple count only on an empty slot, reusing the register holding that entry.
The probe also leaves zero on a miss, so the chain head needs no separate initialization.
Index preparation reuses the run list and names each index wrapper directly from its
arity and keys. The same single plan handles both distributions.

Thirty alternating runs per build, each with eleven warm evaluations, gave these medians
of the warm medians using unrounded times. Every sorted row matched.

| Closed workload | Previous | Paired probes |
| --- | ---: | ---: |
| Chain A | 3.56 ms | 3.54 ms |
| Chain B | 3.53 ms | 3.53 ms |
| Chain B with the tiny first endpoint | 4.57 ms | 3.53 ms |

With the standard benchmark driver, all three chain executables shrank by 120 bytes
each and the points-to executables by 200 to 256 bytes. Depends went from 869,576 to
868,944 bytes and source-deps from 916,840 to 916,320.

## Running prepared schedules directly (2026-12-13, macOS arm64)

A single saved join order still paid for choosing an order from sizes, searching the plan
dictionary and falling back to the fixed order. Recursive components checked sizes each
round. Preparation now saves groups of functions and the indexes each group needs. Both
paths use the same component and round logic. The fixed path starts each group once and
reuses the recursive functions until no tuples change. Its plan count in `datalog.stats`
therefore excludes repeated searches for the same plan.

Compiling another plan restores the planner. Isolates taking a shared program also use it.
Incremental updates can still look up whole rules and variants. Ordinary matching used to
retain those updates through the demand database case. A demand database now carries its
query function. The new `datalog.register-query` registers a pattern before preparation
without running it, so preparing `depends --reach` no longer trains on a single seed.

Against the builds with compact slots, depends went from 861,768 to 808,200 bytes and
source-deps from 907,704 to 850,736. The list of 329 functions reachable from
`shen.shen->kl` in the kernel matched byte for byte.

Thirty alternating runs per build, each with eleven warm batches, gave these medians of
the warm medians. The small batch ran `db.closure` 200 times on the six edges from 1 to
7 in a line. The other batches each ran one join. All sorted results matched.

| Closed workload | Planned | Direct |
| --- | ---: | ---: |
| 200 small recursive runs | 1.176 ms | 0.428 ms |
| Chain A | 3.597 ms | 3.600 ms |
| Chain B | 3.548 ms | 3.561 ms |
| Tiny first endpoint | 3.634 ms | 3.641 ms |

## Keeping the schema without the rules (2026-12-13, macOS arm64)

A prepared run needs relations, constants, constructors, equivalences and key modes.
Store a schema pointing to these five fields when defining a program or installing
a shared one. The closed builder follows the properties each function reads.
Incremental updates still read the full definition. For proofs, `datalog.explainer`
captures one definition before saving. This lets depends keep the rules for
`--why` while dropping those for the main program and its demand query.

With the development runtime, source-deps shrank from 810,364 to 785,936 bytes.
The schema alone grew depends by 1,996 bytes because `datalog.explain` could still
read any definition. Capturing the proof program brought it from the original
769,724 bytes to 762,392. Clearing the reader caches brought it to 745,288.

## Reading a key's best as rounds end (2026-12-14, Apple M3 Max, against a946fa28)

A review compared `datalog.run` with `datalog.run-naive` over random programs of three base and
three derived binary relations, each sometimes `min`, `max` or an equivalence: 20 of 1,000
differed, and v0.16 differed on the same ones. Shrunk, two causes remained.

- **A tuple replaced in the round it came in was read.** A better tuple was added after a worse one
  of its key in the same round, and the next round read both, as dead tuples stay until the
  component ends. With `(rule (best 0 V) <-- (seen X) (cand X V))` and `(rule (seen V) <-- (best _ V))`
  in one recursion, `seen` held 2 when the facts listed `[cand 4 3]` before `[cand 4 2]`, and not
  the other way round. Now a better tuple replaces in place one that came in the same round,
  past the position the last merge left in the relation's meta, and appends only after one a round
  has read. A key decides whether a tuple is new, so the relation's own table takes tuples at the
  merge, by a kernel over the new range, and an overwrite leaves nothing stale there. A round reads
  each tuple that was the best when a round ended, which is what the guide already said; the
  reference now keeps those too, until its stratum ends, and the order no longer matters.
- **The reference closed equivalences a pair a round,** by their three rules among the others, so a
  `min` relation over an equivalence kept a value from a partly closed class for a round. The
  classes close at each merge, so the reference now runs the equivalence rules to a fixed point after
  each round.
- **Adds:** which tuples were ever the best depends on all the facts, so a run on the first facts,
  then an add, could keep what a run of all of them never had, as `[k 2]` best before the add and
  `[k 3]` with it. `datalog.add` now evaluates again a recursion through a relation of one tuple a
  key. Adding one edge at a time to the shortest paths below went from 2.2 to 23 ms an add, a run
  of the component, as a removal costs; without it, generated programs differed in 2 of 300.

Shortest and widest paths over 20,000 nodes and 200,000 edges, three runs each, alternating builds:

| ms | Before | After |
| --- | ---: | ---: |
| `dist`, `min` | 45–48 | 37–40 |
| `widest`, `max` | 110–113 | 79–88 |

`dist` made 96,669 derivations instead of 107,439, as tuples overwritten within a round derive
nothing the next.

- **Rejected: compacting at each merge.** Making the relation again from its keys after any round
  that replaced a tuple, as the component's end does, matched the reference without stale tuples,
  but cost a pass over the relation a round: `dist` went from 45 to 70 ms and `widest` from 110 to
  146.
- **Not done: adds from what grew for monotone uses,** as `dist` is, where a stale value derives only
  what is refused. Telling them apart needs an analysis of how each rule uses the value.
- **Checked:** 5,000 random programs of the review's kind, no difference in runs, fixed plans,
  adds, adds after removals or removals; `make test-datalog`, and `make test-closed`, whose closed
  program has a lattice. `tests/datalog-generate.shen` now makes chains of three to five binary
  atoms, which reach the chain planning above in 13 of 300 programs where none did, and, for
  `tests/datalog.shen` only, `min` and `max` relations, which take part in a recursion in 49. With the
  evaluator before, the new tests fail 17 checks.

## Batching additions to shortest paths (2026-12-14)

On an M3 Max, started two databases from the same 100,000 weighted
edges over 20,000 nodes, with node zero as the source. Added ten
unit-weight edges from zero to nodes 1 through 10, one database
receiving ten calls and the other one batch. The sorted distances
agreed in all eight pairs. After the first pair the medians were
183 and 16 ms respectively, timing only the additions, singles first.

In a separate run the scan for input facts of the distance relation
took 0.31 ms against 16.1 ms for a single update. Skipping that scan
alone would recover little of the cost. Batching helps when callers
need only the final result. It leaves the cost of a single add open.

## Continue bounded shortest paths after an addition (2026-12-14)

A shorter distance can only improve a candidate formed by adding the
same edge weight. For the guide's two-rule shortest paths, continue
from the best distances when all seeds are zero, there are no input
distance facts and all weights are nonnegative and small enough.
Recognize the rule by its variables and operations. Reusing a distance
as a join key would invalidate the argument.

With nonnegative weights, closing a cycle cannot give a shorter path.
Even a rejected candidate needs at most one edge beyond a simple path,
so it uses at most the number of edges in the graph. Check the weights
in the stored relation against that bound before each affected update.
This preserves overflow errors from earlier rounds. Fall back to
recomputing when the check fails. As before, recompute dependent
relations that could lose tuples. Skip compaction when neither facts
nor rules added tuples to the component.

On an M3 Max, compared with recomputing the component on each add.
Started with 100,000 generated edges over 20,000 nodes, weights 0 to 9,
source zero. Added unit edges from zero to nodes 15 down to 1, one per
call. Timed the calls alone. Nine pairs of processes in shuffled order
after a warm-up pair. Each final set of distances matched a fresh run.

| Median, ms | First addition | All individual additions | Total for fifteen |
| --- | ---: | ---: | ---: |
| macOS arm64 | 14.9 → 7.5 | 12.3 → 2.5 | 188 → 50 |
| macOS x86-64 under Rosetta | 27.3 → 18.1 | 20.1 → 4.4 | 314 → 91 |

Also compared each of five additions on 1,000 small random graphs
with a fresh reference run on all facts. All matched on arm64 and
under Rosetta with GC stress every 1,000 words on the latter.
Regression cases cover atom and summand order, a downstream relation,
new sources, joins on the distance and overflow in an earlier round.

## Rounds are a component's (2026-12-14, Apple M3 Max)

A review of "Reading a key's best as rounds end" above found two more differences, both as old as v0.17.

- **The reference rounded over a whole stratum.** With `p`, a transitive closure, read by
  `(rule (best 0 V) <-- (seen X) (p X V))` in a recursion of `best` and `seen`, the reference
  evaluated `p` and `best` in the same rounds, so `best` read 2 when `p` had it and 3 a round later,
  and `seen` held 2. The engine completes `p`'s component first, so 2 and 3 come to `best` in one
  round and only 3 is read. A rule that never holds, `(rule (p X Y) <-- (seen X) (e X Y) (start Y))`,
  puts `p` into the recursion, and then the engine reads 2 too. So which tuples were the best when a
  round ended depends on how rules group into components; the guide now says so. The reference now
  evaluates the engine's components in its order, each a round of the rules that read nothing of
  it, then rounds of all its rules, then each key's best: the program keeps the components where it
  kept strata, which only the reference read, and the strata code went. **Not built: rounds that
  do not hang on the grouping,** such as every relation in a stratum stepping together, would need
  the engine to interleave components it now finishes one at a time.
- **An add of a fact its key refused changed nothing.** Running `(rule (best 0 V) <-- (cand V))`,
  `(rule (seen V) <-- (best _ V))` on `[cand 5]` and adding `[best 0 1]` left `seen` without 1, as
  the insert refused it and the relation had not grown; a run of both facts reads `[best 0 1]` for a
  round. A fact given to a relation of one tuple a key in a recursion now counts as a change, so the
  recursion is evaluated again. The bounded shortest paths above already took no shortcut once a
  `dist` fact was given, as the bound on sums does not cover one: adding a cost that its key refuses,
  an equal one or a better one, alone or with an edge, gives what a fresh run and the reference do.
- **Not fixed: an explanation of a tuple derived from a best since replaced.** `datalog.explain`
  raises "no derivation of ... found" for such a tuple in about 1 in 400 programs of the review's
  kind. It is older than v0.17, and left for its own change.
- **Checked:** 5,000 programs of the review's kind with no difference; `tests/datalog.shen` has both
  cases, the grouped variant, and 40 random graphs of a closure read by a `max` and a `min` relation
  whose values give the next round's join value. Against the evaluator before, these fail 277
  checks, 19 of the 40 graphs among them. `make test-datalog`, `make test-datalog-swipl` and
  `make test-closed` pass.

## Continue widest paths after an addition (2026-12-14)

The two recursive rules in the guide compute the minimum of the edge
weight and the capacity so far. A better incoming capacity can switch
branches but cannot reduce that minimum. Require complementary tests
on the same edge relation, distinct variables, a constant start and
no explicit capacity facts. Otherwise keep the full evaluation.

Used the preceding shortest-path benchmark with weights 0 to 999,
starting capacity 1,000 and fifteen new edges of weight 999. Compared
with recomputing on each addition, nine pairs in shuffled order after
one warm-up pair. The final capacities matched a fresh run each time.

| Median, ms | First addition | All individual additions | Total for fifteen |
| --- | ---: | ---: | ---: |
| M3 Max, macOS arm64 | 25.1 → 13.5 | 36.3 → 1.7 | 567 → 78 |
| Ryzen 5 5600X, Linux VM | 38.8 → 19.7 | 59.0 → 2.8 | 933 → 124 |

Compared 5,000 additions on small random graphs with weights from
−5 to 5 against a fresh reference run on both machines, under GC
stress on the Ryzen. All agreed. Regression tests include a change
of branch and two similar rules on different edge relations where
an improvement removes a consequence.
