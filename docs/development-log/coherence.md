# Shared code and consistency across libraries

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Duplicates folded (2026-12-05, Apple M3 Max)

What the review of the libraries found written twice, each folded into one definition that the copies' callers
share, and checked by the suites of each.

- **HTTP's field syntax in the `http` module.** curl wrote its own token and field-value tests a byte at a time,
  its own whitespace trims and field-line split, and `http/request` and `http/response` each had a copy of the
  value test. `http/head.shen` holds the classes, `token-range?`, `value-range?`, the trims, `field-colon` and
  `field-value`, and `field-values`, which `http/request` and curl's typed part both had; curl requires `http`. A
  response line checked whole is not checked again after its colon. 26 lines fewer.
- **Not folded: the write loops of `curl`, `fs` and `process`.** Each writes a view to a sink with
  `io.write-some` until it is all taken, which looks like `io.write-all`, but each adds what a write took to a
  count kept across the whole stream, curl's `sink-state.written`, fs's copy state and process's collector
  count, and keeps it where the sink raises: curl and fs trap the raise, and the error carries the bytes taken
  before it. `io.write-all` gives the progress within its one view, and none where the sink raises. Put in their
  place, the suites' sinks that fail after taking some bytes lost the count: process's "failed sink preserves
  each acknowledged short write" got 0 for 5, and curl's "sink error preserves exact partial progress" 0 for 137.
- **The change tools over the Git library.** The gatherer and change-history each peeled a tag to its commit by
  reading tag objects, which `git.resolve-revision` with `^{commit}` does; the gatherer walked `Base..Head` in
  Git's log order itself, marking Base's ancestors and keeping a queue by date with Git's rule for equal dates,
  which `git.each-commit` already had but for the hidden base; and change-history asked whether one commit is
  another's ancestor through `git.merge-bases`, which marks all of the first's ancestors, where the library's
  walk from the second stops at the first. The library gains `git.each-commit-between`, the log walk with the
  base's ancestors marked as seen before it starts, and `git.ancestor?`; the gatherer's several subjects are now
  `log-entry`'s, Git's subject, rather than its first paragraph untrimmed. shen-git's `log` takes
  `BASE..REVISION`, which its suite compares with Git's on commits that share a time; over this repository the
  walk gives `git log HEAD~60..HEAD`'s 60 commits in its order. The tools are 73 lines shorter, the library 15
  longer. Left: the gatherer's string sort, as the library's `order-by` and `bytes<` are its own, not its API;
  and the dozen helpers both tools copy, one to three lines each, which differ in their limits and in the tool
  their errors name, too little for a module of their own with imports in both and a third file in the maps'
  cache key.
- **The example applications over `bytes` and Datalog.** sqlite-http lowercased a content type and read its port a
  byte at a time, source-deps looked for a NUL and for line ends, and source-facts wrote a byte's two hexadecimal
  digits; they are `bytes.lower`, `bytes.decimal` with 65535 as the limit, `bytes.find` and `bytes.hex`, which the
  three already loaded through `json` and now name. The batch reader of source-deps now adds its view's offset,
  as the line reader did. depends found its deepest functions in Shen, though it exists to show Datalog: a rule,
  `(deepest F D) <-- (depth F D) (= D (max E (depth _ E)))`, gives them. Over the kernel's KL from `shen.shen`,
  `load` and `eval`, the report is the same, 1 deepest at 12 calls, in the same 0.09 s. 26 lines fewer.
- **Datalog's parts through `parallel.map`.** A program that runs in parts spawned an isolate for each, with a channel
  for its database and a monitor for its end, and gathered them itself, which `parallel.map` does with the same
  isolates; datalog now requires `parallel`, and its gather, the replies' channels and their pairing with the
  monitors are gone. A part that raises gives its error after `parallel.map: `, where it was "a part ended without its
  database" and the isolate wrote the error as well; a new check says so. Best of five, three rounds alternated, a
  closure over 300 nodes in 4 parts 1.56 to 1.79 → 1.60 to 1.62 ms and over 40 nodes 0.27 to 0.32 → 0.26 to 0.27: the
  same. 28 lines fewer.
- **One header for the fs and process adapters.** `lib/fs.c` and `lib/process.c` each defined the error their
  replies carry and the constructor of a system error, wrote its text with `strerror` or `FormatMessageW`, and on
  Windows converted between UTF-8 and UTF-16, fs in its path reader and `narrow`, process in `process-win.h`.
  `lib/adapter.h` holds them once, as `static inline` functions, and `make` rebuilds both adapters when it changes. A
  Windows message now ends where the conversion did, where the buffer's zeros ended it. Both build with `-Wall
  -Wextra -Werror` here; the header's Windows branch was checked with `clang -fsyntax-only` against declarations of
  the calls it makes, as no Windows compiler is at hand, so CI's Windows job is its first build there. 37 lines fewer.
- **Paths through `io/file` in mmap, sqlite and curl.** Each of the three took a relative path from
  `*home-directory*` with its own copy of io/file's test for a root, and mmap converted it to UTF-16 on Windows as
  `io.file-native-name` does. They now call `io.file-path-at`, and mmap `io.file-native-name`, so a path means the
  same to all four: an empty one or one with a NUL raises io's error, a directory `cd` set without a separator gets
  one, and on Windows `C:name` is refused, where the copies took a drive as a root whatever followed it. mmap,
  sqlite and curl now require `io/file`; loading mmap alone took 14 to 18 ms and with `io/file` 14 to 15, the same.
  mmap's tests of its own helper became tests through `mmap.read`, the empty path's failing before. 35 lines fewer.
- **One ICMPv4 emitter.** The interface wrote an echo reply and a destination unreachable each with its own copy
  of the steps `emit-icmp6` takes for ICMPv6: the ring's room and the MTU, the IP header, the ICMP header, what
  follows, the checksum, and the publish. `emit-icmp` takes them once; the echo reply passes the request's rest and
  data, and the unreachable its quote, checking its budget first, whose refill counts time and so may come before
  the ring's room. The tests' echo reply is the same to the byte. As many lines, one emitter.
- **The runtime's arrays grow through one function.** Eight arrays grew by hand where the 2026-11 `grow_array`
  change had not reached: the JIT's patches, handlers, inline chains and raise sites, the heap's owned slots and
  large objects, and the loader's sealed slots and packed code. Four needed room for more than one item, so
  `grow_to` takes the count needed, doubling until it fits, and `grow_array` is it for one more. The handler push
  keeps its test before the call, as it is on every `trap-error`. 26 lines fewer.
- **Defining a function, raising and `cn`'s copy, once each.** The loader defined a function with the three steps
  of `program_install`, the JIT's hook, the cell and the sealed slot, which are now `program_define`, for both.
  `sj_raise_value` and `sj_raise_text_value` differed in one line, how the message is made, and share
  `raise_with`. `cn`'s C primitive copied with two `memcpy`s, and the JIT's helper by words with no frame; the
  primitive now allocates and calls that helper, `sj_cn_bytes`. Best of five, three runs alternated against the
  build before: a million short `cn`s with every primitive sent to C (`SHEN_JIT_SLOW_PRIMS=1`) 19.1 to 19.6 → 14.7
  to 14.8 ms, and 2,000 of 100 KB strings, which go to the primitive anyway, 13.3 to 13.5 → 13.3 to 13.4 ms at an
  odd offset and 5.87 to 5.93 → 5.87 to 5.89 at a word's, the same. 12 lines fewer.
- **Not folded in the runtime.** The JIT's table of call sites is not made an `AddrMap`: a site's address comes
  back when freed code's memory is reused, and the table replaces its entry, where `AddrMap` adds another, so
  that its lookups would find the old one; replacing would add a compare to the isolate copier's loop, whose
  map is the same, for 40 lines of a table read only for backtraces. Of the eight places that tell an object
  with a header from a pair, three ask a value, not a word of a space (`closed.c`), two are the isolate copier's
  loops, which write a pair's two words without a loop, and two need the type as well (the heap's census and
  `uncompile`), which leaves the image's save and restore, too little for a helper. Finding the executable's
  directory is three lines in `main.c` and `ffi.c`, and stays in each.
- **Small copies of what is already there.** `layout` and `codec` summed their constants with a function of their
  own each, which is the kernel's `sum`; regex read a `\x` escape's two digits with its own `hex-val`, which is
  `bytes.unhex!`; process/io's `exchange` checked its source and sinks with the four lines of its own
  `io-arguments`; curl's NUL test, fs's test of a temporary prefix and http's end of a chunk size walked bytes one at a
  time for what `bytes.find` and `bytes.span` over a class do; git asked whether an error means a missing path with
  a copy of `fs.absent?`, now exported, but for Windows' two codes, which the library, written for POSIX systems,
  does not meet; the module loader counted and cut strings a byte at a time with
  `@s` where `shen-jit.bytes-length` and `shen-jit.bytes->string` do it; and four files built a 64-bit word from
  two halves, which every Shen reads as fixnums, now `word.of-halves`. That is a call, whose word is boxed as it
  returns: in a typed FNV loop over a million bytes, twenty times, the constant through it took 3.48 s against 2.44
  written as `word.+` of `word.shl`, so the guide's FNV example keeps the operations in its loop and uses it for the
  basis. 52 lines fewer.
- **check-opt's pairs, folded by the check they take.** `implies` and `implies-within`, and the feasibility tests
  under them, differed in calling `smt.check` or `smt.check-within` a budget, and `equiv` and `same-raise` repeated
  `implies`' steps with another formula. `refutes` takes the check, the assumptions and the formula to refute, and
  the four call it; `smt.check` is `smt.check-within` the default budget, so `implies` passes `smt.check` and
  `implies-within` the other with its budget. The 46 checks of `tests/check_opt.shen` give the same verdicts. 13
  lines fewer.

## Coherence across the libraries (2026-12-05, Apple M3 Max)

What the review of the libraries found done two ways where one would do, each made one way.

- **A module requires what it names.** The loader gives a source the rules of everything its module requires,
  directly or through another, so a module that named `result.t` while requiring only `io` worked, and
  `docs/modules.md` asks for each module whose rules a source uses. A scan of each module's qualified names
  against its descriptor found 28 that named another's functions or types while requiring only a module that
  loads it, most of the net modules `buffer` and `net/ipv4`, and three that required one they named nothing of:
  `deadline` and `clock` required `io`, left from when deadlines were `io.record`s, and `net/ipv6-headers`
  `net/ipv6`. The missing ones go at the end of each list, where they have loaded by then, so what loads, and in
  which order, is the same, but for `-m deadline` and `-m clock`, which no longer load `io` and `result`;
  `tests/deadline.shen` loads `io` for its recorded clock.
- **A store's error shows the value it was given.** A layout's field stored in pieces, of 24, 40, 48 or 56 bits,
  was tested by its first store on what was left of the value, so `(deflayout hdr (a 24) ...)`'s
  `hdr.a-> B 0 16777216` said "buffer: 65536 does not fit in an unsigned 16-bit field"; it now tests the value
  whole first, as a field of bits does: "hdr.a->: 16777216 does not fit 24 bits". `buffer.u32-be->` had no test of
  its own, so its error was `shen-jit.bswap32`'s; it now says what `u32-le->` does. The unsigned stores test with
  one shift, `(= (shen-jit.shift-right Value 16) 0)`, where they made a fixnum of the value with `bit-or` and
  compared it twice. 2M stores, best of five, three rounds alternated against the lib before: `u16-le->` 19.5 to
  19.6 → 18.7 ms, `u32-le->` 19.6 to 19.7 → 18.6, a 16-bit field 22.0 to 22.1 → 21.2 to 21.3, a 24-bit one 38.2 to
  38.4 → 38.2 with its new test, and a 4-bit one the same; `u32-be->`'s new test costs 18.2 to 18.3 → 19.1 to 19.2,
  and a 32-bit field 19.6 → 20.7. A field of one store, 8, 16 or 32 bits, keeps buffer's test and text: the
  layout's own test there cost 0.8 ns a store, 7%, to name the field. `buffer.u8->` keeps the primitive's "bytes:
  256 does not fit", which shows the value, as a test of its own would cost on the most frequent store.
- **An adapter's C API is checked where it loads.** curl checked `SHEN_API_VERSION` when a client opened and git at
  each of its six entries, while fs, process and tree-sitter did not check, and both said so through `shen_raise`,
  a call through the very table whose layout they had found to differ. `SHEN_ADAPTER`, from `shen.h`, exports the
  version an adapter was built against, and the runtime reads it where it first finds a function of that library,
  so "foreign: NAME was built for Shen C API N, and this runtime's is M: build it again" comes before any call
  through the table, for every adapter that writes it, and the five do. Their five `EXPORT` macros are
  `shen.h`'s `SHEN_EXPORT`, which a library that writes `SHEN_ADAPTER` needs on Windows, where one marked symbol
  stops MinGW exporting the rest: so the FFI's test library, which marks none, writes the version plainly, and
  sets it to see the refusal, then the call taken. `check-roots` reads `SHEN_EXPORT` as spaces, as it does the
  attributes a file defines, or it checked 32 functions fewer.
- **One model shape and one negated check in the SMT family.** `prop.smt-models` gave models as `[[Var | Val]
  ...]`, read with `prop.smt-value Var Model` and typed `prop.smt-model`, where `smt` gives `[[Name Value] ...]`,
  read with `smt.integer Model Term` and typed `smt.model`; prop's are now smt's, of the variables asked for, and
  `prop.smt-value` and its type are gone. `smt.valid?`, `egraph/smt`'s check of a rule and check-opt's probes each
  checked the assumptions with the goal negated beside them; `smt.prove` does, giving the result with its proof
  or counterexample, and the three call it. Not made one: `egraph/smt`'s `proved`, `refuted` and `inconclusive`
  carry the rule's name, and check-opt's verdicts a `vacuous` for assumptions that contradict, which `smt`'s three
  results have no room for.
- **UDP's two outcome families, two datatypes.** `udp.shen` gave `send-result` and `receive-result` one datatype,
  `results`, where each family has its own. Left as they are: DHCP's ports, written in the interface, which sits
  below `net/dhcp` and routes its broadcasts before an address is set, once each with a comment; and IPv4
  reassembly, whose slots expire after 30 s, as IPv6's do after 60, without IPv6's `expire` and its ICMPv6 Time
  Exceeded, which RFC 8200 asks for and RFC 1122 only advises for IPv4, a feature rather than a fold. Three more
  change the stack's API, so they waited for a decision, which took all three, below: `udp.` and `tcp.` without the
  `net-` of the other net modules; `net-interface.udp-send`, `udp-recv-into` and `udp-dropped` acting on the
  first binding where `udp-send6` names its port; and `net-dns.poll` taking the time where DHCP's `poll` and
  Ethernet's `pump` read the device's clock and take a budget.
- **IPv4 reassembly's time exceeded, since** (2026-12-05). `net-fragments` has IPv6's `expire` and
  `next-deadline`: the interface's `poll` expires IPv4's slots as it does IPv6's, and a datagram that expires with
  its fragment at offset zero, sent to this host and not poisoned by an overlap, gets an ICMP time exceeded, code
  1, quoting that fragment's header and 8 bytes, within the budget the unreachables spend; `next-deadline` gives the
  earliest slot. A slot whose datagram came whole now expires at -1, as IPv6's do, where it was 0, which expiry
  would have taken for a deadline passed. The entry above was wrong about RFC 1122: its 3.3.2 requires the
  message, a MUST where fragment zero came, as RFC 8200 does for IPv6. The timeout stays 30 s, as Linux's,
  where it recommends 60 to 120 s.
- **A word too large for a fixnum, and `SHEN_JIT_GC_STRESS`, said one way.** A word that does not fit a fixnum said
  "the word N does not fit in an integer" where native or typed code boxes it, "foreign: the result N is too big
  for an integer" from C, and "shen-jit.s64: the value at I does not fit in an integer", which named the index
  and not the word; the other two now say what the first does, `s64` with the word and the index.
  `SHEN_JIT_GC_STRESS` was read with a bare `strtoul`, so `abc` meant none and `1M` meant 1; it now ends the
  process with "is not a count", as the size settings do with what is not a size. Not changed: the FFI's
  `shen-jit.foreign:` and `foreign:`, which follow the runtime's rule, the primitive's own name for a description
  it cannot take, which `define-foreign` never gives it, and `foreign:` for what was declared and for calls, as
  `lib/ffi.shen`'s errors say.
- **Exports nothing used.** `io.eof?` and `io.tag?` had no caller and no page; `git` exported its index and pack
  headers' accessors, which only its own files read, as the namespace lets them without; and `prop` defined
  `min-fixnum` and `max-fixnum` and used neither. All gone.
- **The interface's UDP calls name their port.** `net-interface.udp-send`, `udp-recv-into` and `udp-dropped`
  were written when `net-interface.make` bound one UDP port, and kept acting on the first once `make-host` bound
  a list: a host on 53 and 5353 read only 53's queue through them, and 5353's filled and dropped. Each now takes
  the local port after the interface, as `udp-send6` does, and finds its binding as `udp-binding` does, a walk
  of the few ports a host binds; a loop that wants none takes the binding once. The multiport test receives
  on, counts the drops of and sends from the second of two ports.
- **DNS reads its link's clock.** `net-dns.start` and `net-dns.poll` took the time from the caller, where DHCP's
  client and the Ethernet and TUN pumps read their link's, and `poll` read up to 4 replies, where the others take
  a budget. Its deadline, which a caller waits on beside the interface's, could then follow another clock than
  the link's. Both read the clock of the link its inbox is on now, through `udp.peer.device`, which `udp` now
  exports, and `poll` takes a budget. The clients test steps the link's clock: no resend at 999 ms, one at 1000.
- **`udp.` and `tcp.` are `net-udp.` and `net-tcp.`** Every other `net` module's namespace is `net-` and its name,
  and these two, the ones written most, were the exceptions. A script renamed 1,046 names and `use` forms in 27
  files, leaving file names, `net-wire`'s `udp` layout, the layouts named `tcp` in `layout`'s comment and test, a
  Python socket named `udp` and this log's entries; ten lines it took past 120 columns were reflowed. The modules
  are still `net/udp` and `net/tcp`, and a namespace keeps the short names with `(use net-udp => udp)`.
- **The stage 0 files, listed once for C.** `main.c` and `tests/test_kl.c` each listed them, the test with the port
  and the lowerer after the extensions, where the executable loads them before. `src/runtime/stage0.h` holds the
  list, and the test loads what the executable does, in its order: the self-hosting check lowers its 1520 defuns
  the same. Left: `tools/scan-bytecode.shen`'s copy, in Shen, which now names the header, and the lowerer's
  `stage0.shen` and `check.shen`, which list the kernel alone, for lowering it.

## What modules and typed programs cost outside typed code (2026-11-17, Apple M3 Max, against main)

- **Image and startup.** The image is 1,339,584 bytes against 1,179,472 (+14%), most of it the lowerer, whose
  code is 458 KB against 200. A script of one expression starts in 4.57 ms against 4.43 (40 runs, three sets,
  medians).
- **Loading `buffer`** takes 18.8 ms against 10.8 (15 runs, three sets, medians), 8.4 of them for `numbers`, its
  declarations and datatype, which `buffer` requires for its typed checks; the HTTP stack 99 against 88 (from the
  review). Untyped callers gain nothing from the types: `buffer.u8` loaded `tc-` runs as fast, and its gain over
  main comes from the checks written out in it. Not done: a typed buffer as a module of its own, or a cheaper
  `declare`, more machinery than the 8 ms.
- **Left as small.** A typed definition that calls a function other than on its way out is lowered with
  registers, refused, and lowered again boxed: 150 of them load in 18.0 ms against 16.2 typed `number` (from the
  review), about 12 µs each. `let-ok` when not sealed makes a closure at each step and calls `bind` behind its
  inlining test: a chain of three, 10 million times, 166 ms against 92 for the old inline `io.let-ok`, and 105
  sealed, a few ns a step beside the system calls such chains wait on. Applying the lambda in place there would
  copy it into both the inlined body and the call behind the test, at each step of a chain, so a chain would
  grow exponentially without a limit on size.
- **Libraries keep no KLambda** (2026-11-21, Apple M3 Max, against main before it). The kernel's
  `shen.record-kl` puts every definition's KLambda on its name's `shen.source`, for `ps`, which the port's
  `shen-jit.code` also reads, and nothing else does. For the libraries it was most of what they kept live: loading
  `native` added 300 KB to the 273 KB of the image, `json` 1.5 MB and `http/request` 1.6 MB, all copied at each
  collection. A library found in the installation's `lib/`, the last two of the loader's roots, now records none,
  as the kernel's definitions have none; a program's own modules, and a library found on `SHEN_JIT_PATH`, keep
  theirs, and `tests/buffer.shen`, which reads `buffer`'s code, loads it so. The live heap after loading `native`
  is 303 KB, `json` 903 and `http/request` 913. Median of five alternating runs: `http.read-request` 8.09 and 5.08
  µs a head, its collections 0.231 and 0.074 s; `json.parse` of a 400 KB document 1.63 and 1.57 ms. Built
  `shen-git` is 3.9 MB against 6.1, its live heap 1,222 KB against 3,099, and `log` on this repository takes 24.8
  ms against 27.1, `status` 32.7 against 34.9, `ls-tree -r` 17.8 against 19.0 (seven runs each).
- **Rejected for it: native code assembled ahead, and unloading `native`** (2026-11-21, Apple M3 Max). Before the
  KLambda was found to be the weight, `bytes`' native code was written to a generated file of `shen-jit.install`
  forms, by a tool that captured what `install-code` checked, with a test that the file was current, so that
  `bytes` did not load `native`: the live heap after `bytes` went from 610 KB to 293, `http.read-request` from 7.91
  to 7.34 µs, and a script loading `bytes` started in 12.1 ms against 29.1. With no KLambda kept, `native` costs
  some 30 KB, and only the startup of scripts that are not built would gain, for generated code to keep current.
  Unloading `native` once the modules needing it have loaded would need the runtime to undefine functions, which
  it cannot, the loader to know what each module defined, and Datalog, which assembles at run time, to load it
  again.
