# Grammars, streaming input and typed parsers

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Grammars over byte views (2026-11-08, M3 Max, macOS arm64, against the scanner written by hand)

The parsers in `lib/` are loops over a buffer, a position and an end: fast, but long. `defcc` reads like the
grammar it implements, but it reads lists with `hd` and `tl`, and each step allocates the pair of the remaining
input and a value. **Rejected before building:** turning a span into a list of bytes and running `defcc`, and kernel
hooks for other kinds of input, which would change every port and still allocate at each step.

- **Built:** `lib/grammar.shen`, a macro, `defgrammar`, with `defcc`'s notation where the meaning is the same. Each
  rule becomes a `define` over the buffer, a position, the end and a parse state, returning a position or -1. 253 lines
  of code, no change to the runtime or the kernel.
- **Values** go through the state, not the return: a rule with `:=` stores its value, and its caller reads it only
  if it names the rule. Returning a pair, as `defcc` does, would allocate at every step of a scan.
- **Errors** are `(require Items... Message)`, a cut with a reason: -2 and a message in the state, which alternatives
  and loops pass up. A clean match pays nothing for it, and no handler is installed. A furthest-failure report, as
  PEG tools give, was left out: it would store on every failed alternative, the most frequent path.
- **Input ended and invalid are not told apart:** every client frames a complete unit first.
- **Repetitions take one item:** the kernel's macros rewrite `(* A B C)` into `(* A (* B C))` before a later macro
  sees it, so `(*` and `(+` with several items would change meaning silently. They are refused instead.
- **Arity at read time.** A file is read whole before any of it runs, so a loop's helper, compiled while the
  grammar is read, called the rules it names, and itself, curried. The macro now stores arity 4 for every rule it
  names, as `define-native` does for its own names, and the calls are direct.
- **Speed.** A loop over a byte class, `(+ <tchar>)`, against `http.token-range?`, five alternating rounds in
  one process, load average 2.7 to 2.9 from other work: 210 bytes take 1,080 to 1,100 ns either way, and
  21 bytes 114 to 116 ns against 106 to 111. The difference is the state record each parse allocates. A first entry
  point read the view with `buffer.owner`, `buffer.offset` and `buffer.end`, a check each, and cost 24 ns more per
  parse; it now checks the view once, as `cursor.shen` does.

## Grammars in the libraries (2026-11-08, M3 Max, macOS arm64, against the scanners written by hand)

Each use was kept only if it was clearly shorter and clearer, its speed within noise of the code it replaced, and the
suites of that library passed unchanged. Times are old and new library files loaded by the same executable, in
alternating processes, each a loop over the case in one process, under a load average of 2.3 to 4 from other work.
`make bench-independent` runs workloads that load none of these libraries, so it cannot move with them: run once on
the branch, under a load of 1.8 to 2.7, it gave startup 4 ms, kernel tests 187, extensions 25, the standard library
67, the contract examples 14 and THORN 231, 198, 192 and 250, as the row of 2026-11-06 below.

- **HTTP request line, kept.** `http.<request-line>` reads as RFC 9112 does, method, target and version, with
  CONNECT's authority and OPTIONS' `*` as alternatives, and 20 lines of code replace 33. Ten alternating rounds of
  `http.parse-request`: a three-field head 904 ns (893 to 943) by hand against 916 (909 to 929), and a browser's
  eleven-field head 3,648 (3,600 to 3,716) against 3,642 (3,584 to 3,687). It needs `lib/grammar.shen` loaded first.
  `grammar.parse-range` was added for it, to parse a range the library has already checked without making a view.
- **HTTP fields, rejected.** `http.<field>`, a token, a colon, and a value without its outer whitespace, was 14
  lines against 9, and slower: with the request line, 880 ns against 1,060 for the small head and 3,560 against 5,400
  for the browser's, five rounds. A grammar walks every byte of a value to find where it ends, at about 5 ns a byte,
  while `http.field` reads only the whitespace at either end, since `http.line-end` has checked the bytes between.
  Tried again with byte tables and rules compiled in place, below: 924 ns (908 to 943) against 904 (873 to 919) for the
  small head, and 4,033 (3,967 to 4,075) against 3,682 (3,602 to 3,809) for the browser's, six rounds. A byte of a value
  now costs about a nanosecond, but the hand-written code reads none of them. Still rejected.
- **Byte classes in place, kept.** A rule that is only `B where Guard` is now tested where a rule read after it
  names it, instead of called: `(+ <tchar>)` is one loop with no call per byte. The token loop above went from
  equal to faster than `http.token-range?`: 21 bytes 107 to 110 ns against 113 to 115, and 210 bytes 1,068 to 1,080
  against 1,153 to 1,164, five rounds. The request line stayed where it was, 920 ns (905 to 961) against 905 (889 to
  917) and 3,661 against 3,666, eight rounds: its parts are short.
- **Chunk extensions, kept on the frequent case.** `http.<chunk-extensions>`, `;` and a name, perhaps `=` and a token
  or a quoted string, with optional whitespace, in 13 lines, replaces `http.chunk-extensions`, `http.chunk-quoted` and
  `http.token-end`, 37. The chunk size stays by hand, as its overflow check needs the body limit. A size line with no
  extension, nearly every one, never reaches the grammar: 60 to 64 ns either way, and a body of 50 such chunks 56 to
  59 µs either way, six rounds. **A line with an extension is slower:** `1fa0;name="value"` takes 210 to 214 ns
  against 130 to 136, and a body with one on each of its 50 chunks 66 to 68 µs against 62 to 63. About 25 rule calls
  per extension against 8 calls by hand, which neither defining the classes first nor scanning quoted text by runs
  changed. Kept by Wirth's rule, as extensions are the exceptional case and the frequent one costs nothing, though
  this is the one use outside "within noise" for some inputs: dropping it is reverting one commit.
- **Helpers before the file's own functions.** A loop's helper was compiled as its grammar is read, before the
  file's own definitions exist, so a guard calling one of them went through `fn`; the rule itself, compiled later,
  calls directly. Returning `(package null [] ...)` from the macro would splice the
  helpers into the file as ordinary definitions, compiled in order, and works for files, but `-e` and the REPL
  evaluate only the first form a splice gives, which would drop the rule itself. Rejected.
- **Loops compiled at their first call, kept.** `eval` curries a call to a function not defined yet, and a file's
  definitions get their arities only once the whole file is read, after the macro has run, so a loop called a guard
  written in its own file through `fn`, which also kept it from being inlined. A loop is now a stub that compiles the loop at its first call. JSON numbers below went from 70 to 65 µs,
  a chunk extension from 210 to 200 ns, and the request line to 928 ns against 925 by hand, and 3,725 against
  3,738, eight rounds. A loop saved in an image before its first call compiles in the loaded image.
- **Fail evaluated only on failure, kept.** The parse forms tested the result in a function and so evaluated their
  Fail argument on every call: a lambda, as the HTTP request line passes, was made each time. The test is now in
  the expansion.
- **JSON scalars, rejected.** Numbers as `json.<number>`, optional minus, a required integer, an optional fraction
  and exponent with required digits, in 8 lines against 23, and literals as `"null" := null; "true" := true; "false"
  := false;`, under the arrays, objects and strings written by hand, which carry the depth limit, which a rule cannot
  take as an argument. 200 objects of six members took 141 to 150 µs against 137 to 139, 1,000 numbers 65 to 67
  against 56 to 57, and 900 literals 35 to 37 against 41 to 42, four rounds, with the loops above. Each number pays for
  a parse state and four or five rule calls where the scanner makes two or three. Literals gain from comparing bytes
  where `json.scan-literal` takes the text apart with `pos` and `tlstr`, which the scanner could do by hand; three
  lines saved would not pay for making every JSON user load `lib/grammar.shen`.
- **Binary frame headers, rejected.** `(u16-be Tag) (u32-be N) := [Tag N]` read the header 4.4 times as fast as
  `frame.uint`, 22.5 ns against 100, five rounds of a million. But it saves one line, and the gain comes from reading
  the bytes after one check of the view, where `frame.uint` makes six checked `buffer.u8` calls, which it could avoid
  by hand. Not worth making every framing user load `lib/grammar.shen`. `tools/buffer-parsers.shen` was left as it is:
  it shows the cursor API, and its payload's length is counted by its header, which a rule cannot take as an argument.
- **What those two rejections showed, done by hand, kept.** `json.scan-literal` compares bytes with a list of the
  literal's bytes, where it took the text apart with `pos`, `tlstr` and `string->n` at each byte: 900 literals 31.5
  to 32.0 µs against 39.4 to 40.0, and 200 objects 130 to 134 against 133 to 135, five rounds. `frame.next` keeps the
  raw bytes of the header it makes, and `frame.uint` reads them without a view to check at each byte: reading 100
  frames of 18 bytes from memory, 499 to 509 ns a frame against 595 to 600, five rounds.
- **A parse state passed in, rejected.** A caller that parses often could make one state and pass it to each
  parse, and a new state need not fill its first slot. Neither shows: a 21-byte token took 98 to 99 ns with a new
  state or one passed in, and 99 to 102 with the fill, four rounds. The state is a bump allocation of four words.
- **Small rules compiled in place, kept.** A rule of at most 12 items that does not name itself is compiled into the
  rules read after it, up to three deep, instead of called, and a loop over a byte class tests its first byte in
  place and is called only when it matches, as optional whitespace usually does not. 31 lines. Five rounds each: a
  chunk extension 182 to 187 ns, from 196 to 203, against 131 to 138 by hand; the token loop 102 to 107 ns against 116
  to 117 for 21 bytes, and 993 to 1,011 against 1,168 to 1,192 for 210; the request line level, 913 ns against 911,
  and 3,678 against 3,680. The rejected JSON numbers, remeasured: 58.2 to 58.9 µs against 57.0 to 58.0, where they
  were 17% slower, and 200 objects 139 to 140 against 136 to 139. Still left by hand, as a grammar would make every JSON
  user load `lib/grammar.shen` and need an entry point for a match of a prefix. What remains of the chunk extension's
  cost is its shape: nested optional parts and a recursive rule for quoted text.
- **Byte tables for classes in loops, kept.** By a loop's first call, the functions its classes' guards call exist,
  so it evaluates each guard for all 256 bytes and tests a table of them, embedded in its code. A guard that raises
  stays a test. 15 lines. The token loop, whose guard searches a list for punctuation: 21 bytes 54 to 56 ns against
  113 to 116 by hand, and 210 bytes 429 to 433 against 1,152 to 1,181, five rounds. A chunk extension 139 to 142 ns
  against 130 to 131, and a body with one on each of 50 chunks 62.4 to 63.1 µs against 62.0 to 63.3, four rounds:
  level, where it was 7% slower. Counter names, long, 106 to 108 ns against 116 to 118 before tables. A table cached
  per class would go stale when the class is defined again; each loop makes its own, 256 bytes, once.
- **Rules with parameters, kept.** `(defgrammar (<rule> P...) ...)`, called as the item `(<rule> Arguments...)` or
  from an entry point, as `(grammar.parse (<list> 0) View Fail)`: what a JSON grammar needs for its depth limit, or a
  quoted string for the quote it began with. A rule compiled in place has its parameters renamed and bound to the
  arguments, which are evaluated first, and a loop's helper now takes the bound variables its body uses, which also
  lets a loop's item use a value matched before it. A rule with parameters is not a byte class. 65 lines, which bring
  the macro to 389. Nothing that does not use them changed: the grammar and HTTP suites pass as they were.
- **JSON as a grammar, with parameters, kept.** `json.<value>` takes the depth and its limit, `json.<members>` the
  dictionary of keys seen; arrays and objects are recursive rules, which ten million frames deep showed safe for any
  input under the byte limit. A string without escapes is its own text, `(text json.<raw>)`; one with escapes is
  checked by the grammar and decoded by the scanner's decoder, which now copies the runs between escapes. The escape
  decoder and the UTF-8 width the encoder uses stay by hand. The part the grammar replaced, 97 lines of code, is 68;
  the decoder as a whole 177 to 163. Four alternating rounds, against the scanner of the commit before, in µs:

  | Document | By hand | Grammar |
  | --- | ---: | ---: |
  | 1,000 numbers | 58 to 59 | 49 to 51 |
  | 200 objects of six members | 139 to 143 | 83 to 85 |
  | 900 literals | 34.6 to 35.1 | 20.4 to 21.7 |
  | 500 ASCII strings | 193 to 195 | 46 to 48 |
  | 500 UTF-8 strings | 186 to 190 | 81 to 82 |
  | 500 strings with escapes | 174 to 177 | 163 to 168 |

  Part of this is the shape the grammar made easy, which the scanner could take by hand: strings without escapes
  copied whole, and runs copied between escapes; before the second, strings with escapes took 228 to 230. Byte tables
  and rules compiled in place do the rest. The JSON suites and both 256-case oracles pass unchanged, and 6,000 mutated
  inputs from two seeds, decoded both ways, were accepted alike with equal values. Of the 3,591 rejections, 3.9% name
  a different problem, as the grammar checks escapes before the decoder pairs surrogates, and 9.5% another offset,
  as a require reports where it began: after a bracket for the nesting limit, after a key for a duplicate. Every JSON
  user now loads `lib/grammar.shen` first, which earlier tipped the scalars alone towards rejection.
- **Counter names in the SQLite example, kept.** `counter-app.<counter>`, `/counters/` and a name of letters,
  digits, `-` and `_`, in 4 lines with its caller, replaces 17. Five rounds of a million calls: `/counters/hits` 49
  to 52 ns against 51 to 53, a 25-byte name 98 to 99 against 148 to 150, `/counters/a/b` 44 to 46 against 34 to 36,
  and `/health` 22 against 14 to 15, as each parse makes a state. A first version made a view of the target and took
  78 ns for `/counters/hits` and 50 for `/health`; it parses the string's bytes as a range now. The difference on
  other targets is under 1% of a request, which every request pays once.

## Streaming input: framing against restarting (2026-11-08, M3 Max, macOS arm64)

Before building a parser that can stop at the end of its input and resume, three ways to parse a value that arrives
in pieces were to be compared: frame it, then parse it complete; parse all that has arrived after each piece, until
it parses; or suspend and resume. The first two were timed with `tests/bench/json-streaming.shen`, the JSON grammar
and the scanner it replaced, under a load average of 2.5 to 3.8. The third does not exist, and nothing here asks for it.

| `["a…"]` of 64 KiB, chunks of | Restart: attempts | Bytes decoded | Scanner | Grammar | Frame, then decode |
| --- | ---: | ---: | ---: | ---: | ---: |
| 4,096 bytes | 17 | 0.6 M | 3.1 ms | 3.1 ms | 0.9 ms |
| 256 | 257 | 8.5 M | 33 ms | 33 ms | 0.9 ms |
| 16 | 4,097 | 134 M | 502 ms | 510 ms | 1.0 ms |
| 1 | 65,540 | 2,148 M | 8,040 ms | 8,104 ms | 3.3 ms |

- **Restarting is quadratic,** as expected: a 64 KiB value sent a byte at a time costs 8 s and 2 G bytes of scanning,
  which a client can choose to cause. Framing, a newline here, scans each byte once and decodes once. A 2.9 KB
  document of objects in 16-byte chunks took 4 ms by restarting against 1.2 by framing.
- **Restarting needs "input ended" told from "invalid".** The scanner reports "unexpected end" whenever it reads past
  the end. The grammar reports a require where it began, so a literal cut after `t`, or a `\u` escape cut after two
  digits, reads as invalid, and the restart gave up on the 2.9 KB document fed a byte at a time. A grammar would need
  the furthest position it read to tell them apart, a store on every read.
- **A capture is built where it matches,** before what follows it is checked: each failed attempt built the text of
  the unfinished string, 69 collections against 1 for the scanner, about 2 GB.
- **Kept: framing, then a complete parse,** which every client here already does: HTTP heads and chunk lines, binary
  frames and NDJSON. Suspension is left for a long unframed value, which no client has.
- **Captures built at the end, kept,** as that third finding suggested. A `text` or `span` capture that no later item
  names is bound at the rule's end, after its guard unless the guard names it, so an alternative that fails after it
  does not build it. 24 lines, bringing the macro to 413. The restart above made 2 collections instead of 69, and in an
  ordinary parse a JSON string with escapes no longer builds the text before its first escape, as the first
  alternative did: 500 such strings 158 to 160 µs against 162 to 164, four rounds; the other documents did not move.

## Reading as input arrives (2026-11-08, M3 Max, macOS arm64, against framing and restarting)

`(grammar.read <rule> Reader Fail)` parses a value from a reader as its bytes arrive, without a frame and without
parsing again from the start, and `json.read` reads JSON values that way.

- **Suspension is the reader's wait.** A bounds check that finds the end of what has arrived fills the reader, which
  waits under its deadline, and the parse goes on where it was; its state is its own call stack. A server gives each
  connection a task already, so blocking that task is the suspension. One task driving many parses would need
  continuations captured, which this does not do.
- **In place, in the reader's buffer.** `io.window` moves the queue to the start of the buffer once; fills only append,
  as nothing is consumed until the value is complete, so positions stay valid, nothing is copied, a value is bounded by
  the reader's capacity, and bytes read ahead stay in the queue for the next read.
- **A second variant of each rule, rewritten from the first** at its first streaming call: each `(< P End)` compares
  with the end of what has arrived, in a record the rule gets as its end, and fills on the path where it fails; calls go
  to streaming variants, and spans copy. Complete parsing is unchanged, and a program that never streams compiles
  nothing more. 75 lines, bringing the macro to 488, with `<end>`, an item that matches at the end of the input.
- **"Input ended" is exact here:** a parse that read into the end, with the reader at EOF, could have matched with
  more, whichever rule failed. A first version used the grammar's message unless the failing require began at the end,
  and so called `tru` an invalid literal.
- **Speed,** `tests/bench/json-streaming.shen`, every strategy through the same reader, warmed, three runs each,
  under a load of 1.8 to 2.2; restarting from the comparison above:

  | Input, chunk size | Restart | Frame, then decode | Read in place |
  | --- | ---: | ---: | ---: |
  | 64 KiB string, 4,096 bytes | 3.5 ms | 0.3 ms | 0.1 ms |
  | 64 KiB string, 256 | 35 ms | 1.6 to 1.9 ms | 1.4 to 1.5 ms |
  | 64 KiB string, 16 | 525 ms | 11.9 ms | 6.8 to 7.0 ms |
  | 64 KiB string, 1 | 8.0 s | 173 to 184 ms | 85 ms |
  | 28.8 KB of objects, 16 | | 2.9 to 3.0 ms | 1.0 ms |
  | 28.8 KB of objects, 1 | | 45 to 46 ms | 23 ms |

  Reading in place scans each byte once and copies nothing; framing scans for the newline, copies into a builder and
  decodes. The first streaming read of a grammar compiles its variants, about 2 ms for JSON, which an unwarmed first run
  showed.
- **Found on the way: each read allocates a scratch as large as the reader's free space,** up to the endpoint's bound,
  which a backend fills and the reader copies in. With small deliveries this dominates: a byte at a time made 72
  collections in 85 ms, and 2,014 in 2.25 s with an endpoint bound of 1 MiB. Framing pays it too. Not changed here,
  but in "Read chunks kept by the endpoint" below.
- **Checked:** every chunk size from 1 to the whole of a 250-byte stream of thirteen documents gives the complete
  decoder's values; the remainder after a value, eof, errors at their stream offsets, capacity, a reader's error with
  nothing consumed, arguments to the entry rule, a rule defined again, and spans that outlive the reader's buffer.
- **The HTTP head, read in place, kept.** `http.<head>`, the request line, the fields as a grammar and the blank line,
  each line within 8,192 bytes through a new item, `(at P)`, that binds a position, and at most 100 fields through a
  count parameter, is read by `http.read-request` within the head limit (`grammar.read-within`). The framer scanned
  every byte for CRLFCRLF and copied the head twice, and the parser scanned it again; this reads each byte once. The
  server uses it when the head limit fits its read buffer, 16 KiB both by default, and frames as before otherwise, as a
  socket bounds a reader at 64 KiB. Three runs, through the same reader, load 3.4, framing then parsing against reading
  in place: a three-field head 4.4 to 4.7 µs against 2.7 to 2.9, and a browser's eleven fields 10.0 to 10.7 against 5.5
  to 5.8, whole; in 16-byte chunks 7.7 to 8.3 against 5.4 to 5.8, and 44 to 46 against 32 to 35; a byte at a time 75 to
  80 against 60 to 67, and 553 to 586 against 439 to 474. The field grammar, rejected for a framed head, wins here, as
  the framer had already read every byte of a value.
- **Compiled before the deadline.** The listener's saved image, under GC stress, failed at its first request: the head
  grammar's streaming variants compiled at that request, inside its 5 s head deadline, and compiling with a collection
  at every allocation took longer. `grammar.prepare` compiles a rule's variant and every one it calls ahead; the server
  calls it as a connection starts, before its deadline, and `grammar.read` before it reads. A real server's first
  request no longer pays the compiling either. That still compiled them in the test, at its first connection, under
  GC stress: 5.5 minutes for a test that took seconds. `http.listen` now prepares them too, so a saved image holds
  them: `make test-http` took 1 minute 37 s under a load of 4.3, from over 7 minutes.
- **Same answers:** 44 heads from the request tests, at chunks of 1, 3 and 1,000 bytes, give `http.parse-request`'s
  status and request and leave the same bytes unread; with eof, a cut head, the head limit, a 414 and a 431, 137 checks
  in `tests/http_read.shen`. Messages for malformed line endings may differ, all 400. The macro is 509 lines.
- **2026-11-10, seven found by a review of the grammar and JSON libraries,** each with a check that failed before:
  - A read that met the limit or a reader's failure where a repetition or an option would have gone on returned the
    shorter match, as the result looked at the parse before at why the fill stopped: `123` within a limit of 2 gave
    `12`. The reason now comes first. So the limit counts the bytes a parse looks at: a number of exactly the limit
    needs one more, and `tests/grammar_typed.shen` had expected `[1 22]` from `1 22 333` within 4.
  - JSON's `<utf8>` read a sequence's bytes before checking its first, so the closing quote of a string asked for a
    byte after it, and a read of `"x"` from an open connection waited. The first byte is now checked in a `(where)`
    item, and the rest in a rule of its own, so both stay small enough to compile in place. Decoding 2,000 strings,
    three alternating runs each against the commit before under a load of 2.5, M3 Max: ASCII 236 µs to 214, with
    escapes 271 to 245, two-letter strings 92 to 72, mixed UTF-8 331 to 300 and CJK 432 to 384, as the closing quote
    fails one guard where it went through the three alternatives.
  - A capture left for the end of an alternative was bound around it, so it hid a later plain match of the same rule;
    such a match now drops it. `(+ X)` became `X (* X)`, whose first `X` bound a value named before it; it now
    binds nothing, as the loop does.
  - `grammar.prepare` stops at a variant compiled for its rule's current definition, so a callee defined again kept
    its old variant, which the caller's calls by name. `defgrammar` now turns a rule's variant back into a stub.
  - A `require` checks its literal bytes one at a time, and a bounds check in it that fails reports the end, as the
    guide says; JSON's `tr` now says "unexpected end" rather than "invalid literal".
  - In a read, a span is a copy, so the decoder reported a bad surrogate at its offset in the copy. `(at P)` now
    gives the position in the stream when reading, which costs plain parsing nothing, as a macro takes the stream
    part away, and the JSON string passes it to the decoder.

## Read chunks kept by the endpoint (2026-11-08, M3 Max, macOS arm64, against a fresh chunk per read)

Each read gave the backend a fresh chunk as large as the reader's free space, up to the endpoint's bound, and copied
what it returned into the reader: a 92-byte packet into a 16 KiB reader allocated and zeroed 16 KiB, and into a
64 KiB one 64 KiB.

- **The endpoint keeps its chunks.** A reader asks for its whole free space: the same size read after read while it
  keeps up, which now gets the largest chunk asked for, kept by the endpoint. While it waits for more of a value, its
  free space shrinks with each read, and a chunk of that exact size would be new every time, so those reads get the
  largest power of two below it, kept apart: two chunks at most, at most one and a half times the reader's size, and
  each read at least half as large as it was. The backend contract said the chunk was fresh; now it is lent again,
  which every backend here allowed, as none keeps it. 14 lines in `lib/io.shen`.
- **Not done: reading straight into the reader's buffer,** which would save the copy too. A backend takes raw bytes
  from offset zero, so it would need an offset in every backend's signature, or the reader's own storage lent while
  its queue is empty, which a backend that kept it could write into later. The copy is the small part.
- **Speed,** three runs each, under a load of 2.0 to 2.5. Packets of one size, one per read, 100,000 of them, over an
  endpoint bounded at 64 KiB, and the JSON cases of `tests/bench/json-streaming.shen`:

  | Case | Fresh chunk | Kept chunk |
  | --- | ---: | ---: |
  | 92-byte packets into 16 KiB, `io.read-chunk` | 0.89 to 0.93 µs | 0.29 µs |
  | 486-byte packets into 16 KiB | 0.90 to 0.97 µs | 0.30 µs |
  | 92-byte packets into 64 KiB | 2.29 to 2.38 µs | 0.27 to 0.28 µs |
  | A three-field head, `http.read-request` | 2.07 to 2.14 µs | 1.42 to 1.43 µs |
  | A browser's head, 486 bytes | 4.45 to 4.54 µs | 3.83 to 3.85 µs |
  | 64 KiB JSON string a byte at a time, read in place | 88 to 89 ms | 13.0 to 13.6 ms |
  | The same, framed | 172 to 174 ms | 29.5 ms |
  | 64 KiB JSON string in 16-byte chunks, read in place | 7.1 to 7.3 ms | 0.9 ms |
  | The same, framed | 12.3 to 12.6 ms | 2.0 ms |
  | 28.8 KB of objects in 16-byte chunks, read in place / framed | 0.6 / 1.1 ms | 0.3 to 0.4 / 0.7 to 0.8 ms |

  The packet runs made 466 collections, 33% of the CPU, and now 23, 3.4%. Kept chunks alone left reading in place at
  89 ms a byte at a time, slower than framing's 29: the powers of two brought it to 13. Reading in place stays ahead
  of framing at every chunk size.

## Library implementations checked with their types (2026-11-18, Apple M3 Max, macOS arm64)

Across the migration, inline signatures and typed records replaced trusted declarations above the native and
dynamic boundaries. Private match rules stayed out of client search. Standalone declarations fell from 337 after
the first batch to 187. Of those, 39 cover primitives, generated endpoint accessors and foreign bindings. The
remaining bodies could not be checked against the existing signatures without more changes. That includes 55
numeric wrappers and `json.integer`, which reached the default inference limit.

- **State and cleanup.** HTTP metadata distinguishes unknown lengths and unread bodies from empty ones. Buffered
  readers keep a timeout until queued bytes have been consumed, then permit a retry. Buffered writers preserve
  the progress on a failed flush through close. A file scope dispatches on the open result directly, avoiding
  a continuation allocation between opening the file and entering the scope. Process children keep their
  streams, handle, status and cached close result in named fields.
- **Typechecking.** Each batch held its client inference counts. Representative counts at the time were 12,793
  for grammar, 7,166 for HTTP requests, 3,652 for HTTP streams and 11,879 for process. Checking implementations
  costs inferences at load time, including 19,563 for the buffered reader, 6,886 for the writer, 18,693 for the
  head reader, 45,400 for response metadata before the shared response struct, and 49,720 for filesystem
  operations with directories. Later batches held whole-process grammar and HTTP loads near 63.5 and 59.8 ms.
  Loading `process/io` rose from 86.73 to 92.63 ms (15 alternating runs).
- **Kept faster paths.** Medians of seven alternating runs on one executable and native adapter where used.
  The head scanner's 8,000 captures took 29.1 to 23.4 ms at 1,024 bytes per chunk and 66.3 to 61.9 at 32 bytes.
  A per-byte transition helper was slower at 38.3 and 76.3 ms. A writer's 80,000 small writes were about even
  at 221 to 225 ms. Compacting took 231. Tree-sitter's typed tables cached row counts and reduced node/capture
  scans from 9.35/2.94 ms to 7.02/2.16. Recomputing counts took 11.13/3.56. curl's 300,000 header lookups
  dropped from 28.86 to 27.14 ms by writing only bytes that need folding. Filesystem, deadline, array and
  process timings were close to their preceding batches.
- **Set aside.** A typed JSON grammar met circular value dependencies. A token-only version passed the JSON
  suite but added signatures and increased 200,000 token validations from 15.13 to 16.18 ms. Checking array
  element access through byte conversions lost indexed word operations and took the float dot product from
  7.4 to 13.4 ms. The checked HTTP encoder and token scanner were slower on the short response workload.
  Typing the source lifecycle passed streaming checks but increased 160,000 one-chunk sends from 271.5 to
  279.8 ms and 40,000 eight-chunk sends from 184.2 to 192.3. A list of a child's three endpoints increased
  lookup time from 15.73 to 21.22 ms.


## Typed grammars (2026-11-08, M3 Max, macOS arm64, against the same grammar untyped)

A rule takes a signature after its name, as a `defcc` rule does: `{==> Value}`, or `{T1 --> T2 ==> Value}` with
parameters. Under `(tc +)` each alternative is checked: its value has the value's type, guards are booleans, messages
strings, and arguments to a typed rule's parameters have their types; bytes, `(at P)` and binary fields are numbers,
`(text <r>)` a string, `(span <r>)` a `buffer.view`, and a typed rule's value has its type.

- **Checked as the clauses of a function, not as the rule.** `defcc` types its generated function, whose input and
  value are a pair. A grammar rule's value goes through one state record for every rule, so its function cannot be
  typed. Each typed rule instead gives the loader `<rule>.types`, a function of everything its alternatives name,
  with one clause per alternative, whose body checks the guards, messages and arguments and gives the value. A
  first version annotated a lambda per alternative with `(type ...)`, and its errors said only `type error`; as
  clauses they say `type error in rule 2 of <rule>.types`, as `defcc`'s do.
- **Every rule is a stub under `(tc +)`.** The loader refuses a `define` without a signature, so under `(tc +)` a
  rule is defined as a stub when it is read and compiled at its first call, as loops already were. This also lets
  untyped grammars load under `(tc +)` at all. Under `(tc -)` a signature changes nothing in how a rule runs.
- **Typed clients.** The signature declares `<rule>.parse` and `<rule>.match?`, defined from the same code that
  `grammar.parse` and `grammar.match?` expand to, and under `(tc +)` those two expand to them for a typed rule.
  `grammar.read` stays untyped: its results mix values with `[eof]` and errors.
- **Speed unchanged:** 3,000 parses of a list of 1,000 numbers took 114 to 118 ms, three runs of three under a load of
  2.3, untyped, typed under `(tc -)` through `grammar.parse` and through `<rule>.parse`, and typed under `(tc +)`,
  where each rule was compiled at its first call.
- **Size:** 98 lines, bringing the macro to 607, with untyped grammars under `(tc +)`. A first version, with messages
  that repeated the signature and split it by groups of tokens, took 124.
- **Checked:** `tests/grammar_typed.shen`, 13 checks of typed rules from typed code, and `tests/grammar_typed.sh`,
  14 grammars and clients refused with the message expected, and a typed file's rules read from a reader under
  `(tc -)`.
- **Reads typed too,** the same day: `(grammar.read-result A)`, `[ok A]`, `[eof]` or `[error io.error]`, as `io.shen`
  types its results, and a third client, `<rule>.read`, which `grammar.read` and `grammar.read-within` of a typed rule
  expand to under `(tc +)`. `json.read` is declared with it, and so is `http.read-request`, whose outcomes are the same. On the way, `grammar.read`'s expansion evaluated its
  reader twice, once for the window's size; it binds it first now. 17 lines, 18 typed checks, and a read used at the
  wrong type refused.
- **2026-11-10, eight found by a review of the libraries' types,** each a typed program that loaded and went wrong,
  or a correct one refused:
  - Six rules went both ways with a variable as their conclusion, `S : string` with `S : value` in JSON, and an
    option of one kind with one of another in HTTP, so any `json.value` passed for a string and a listener option
    for a response one. They go one way now; no typed code here used the other. Typed code takes a JSON string or
    array apart with `json.string` and `json.array` instead, which check it. The listener's `[error E]` went one way
    and had premises, so a client could not take `E` out; it goes both ways, which is sound for a constructor.
  - A foreign function defined again kept the type of its definition before, when the new one gave none: `destroy`,
    which removes only the type, now runs then, and for `define-foreign-procedure`.
  - The socket calls had no types, so typed code could not make the integer `io.socket` takes. Ten are declared;
    `recv` and `recv-into` stay out, as a buffer has no Shen type.
  - Grammars: a byte with a parameter's name hid the argument, and the check gave it the parameter's type; an item
    that binds a parameter's name is refused, typed or not. The arguments a typed rule gave a rule defined after it
    went unchecked, as its signature was not known yet; as a file is read whole before it is checked, the check is
    made all the same, against the `.match?` that rule's signature declares, so that rule must be typed. A typed
    rule is compiled at its first call, so a variable only another alternative bound loaded and failed there; its
    definition and every loop's are now compiled to KL, not run, when made, which the kernel checks as it checks a
    definition. Loading JSON and the HTTP libraries took 104 ms against 104, ten runs in three alternating rounds.
  - Refusals are tested by `tests/refused.sh`, which loads each case under `(tc +)` and passes only on a type error,
    so that an error at run time cannot pass for one.
