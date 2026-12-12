# HTTP, JSON and the SQLite service

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Shen features in the SQLite example (2026-11-08, M3 Max, macOS arm64)

A read of the libraries and the example found code that reads like Scheme or ML: index loops, records reached by slot
number, and `[ok ...]`/`[error ...]` unpacked by hand. A feature was used only where it made the code shorter, safer
or faster, starting with the example.

- **Routes as pattern matching, kept.** `counter-app.<resource>` decodes a target into `[health]`, `[counters]`,
  `[export]`, `[counter Name]` or `[]`, and `counter-app.serve` has one clause for each method on each resource, with
  HEAD as GET. Routing was spread over `counter-app.route`, `counter-app.counter`, `counter-app.handle` and
  `counter-app.name`; the API is now one table. 234 lines of code to 231, and a counter's target is decoded once per
  request where it was decoded twice. Its test now asks `counter-app.resource` for the invalid names.
- **A result binding, `let-ok`, not applied to the example:** it has no chain of results to bind; its `[ok]` and
  `[error]` dispatch on what a wait or a cleanup gave, once each. The chains are in the HTTP and I/O libraries.
- **`io.let-ok` in the libraries, kept** (later the same day). `(io.let-ok X Result ... Body)` binds each X to the value
  of an `[ok X]` result and returns the first other result as it is. In the socket and file endpoints, the head reader,
  response output, the connection driver and request bodies, 17 functions existed only to pass `[error Error]` on to
  the step after; they fold into their callers. 2,233 lines of code to 2,171 across the seven files, with the macro 8 of
  them. Steps that add progress to an error, or tell `[eof]` apart, keep their functions. Five alternating rounds: a 1
  KiB response sent to memory 1,436 to 1,456 ns either way, and a chunked body of 50 chunks 56.0 to 57.7 µs against 56.3
  to 57.0. The I/O and HTTP suites and their wire tests pass unchanged.
- **A resource scope, `with`, not applied:** `counter-app.with-db` already is one, as a function that takes a lambda,
  and a macro would add the same cleanup and more code. The export's database lives until its stream closes, which a
  scope cannot express.
- **Named record fields, not applied:** the example has one record, the export's four slots, which a comment names.
  A macro would add more than it removed.
- **Types for protocol state, not applied:** the order was to add them where a mistake they prevent had been made or
  nearly made, and neither the log nor the history has one; the libraries refuse a body read twice, a read in
  flight and a closed connection at run time.
- **Datalog as a query layer and code from specifications, not applied:** the example has no recursive query, and
  there is no schema to generate from.

## Bounded NDJSON batches and HTTP reader sizes (2026-11-07, M3 Max, macOS arm64)

Compared the existing one-row NDJSON source with a bounded batch producer, using the same executable,
100 SQLite counters, own-I/O connection path and 64 KiB reader for both arms. Three three-second rounds,
reversing case order in alternate rounds, after application warm-up; clients checked every completed
export. Production now retains one encoded row plus at most 16 KiB of output, additionally capped by
the sender's Maximum. It fills across row/newline boundaries, checks the deadline during construction,
remembers query exhaustion and never steps the statement again after EOF. HEAD and all cleanup paths
keep their existing rules. Invalid later rows or expiry can fail the first batch before output.

| Persistent export clients | One-row requests/s | Batched requests/s | p95 before / after, ms |
| --- | ---: | ---: | ---: |
| 1 | 1547 | 2168 | 0.672 / 0.487 |
| 8 | 900 | 1636 | 9.972 / 5.918 |

That is 40% and 82% more completed exports. The ordinary 100 short rows now fit in one data chunk,
instead of 100. Long rows still cross batch boundaries without losing UTF-8 bytes or newlines. No whole
query result list is collected. The prepared statement and database stay owned by the response source.

Separately compared 4/8/16/64 KiB readers through the new numeric `read-buffer-size` option, again three
alternating rounds. Eight clients measured 1 KiB GETs and 128 KiB binary POST/echo bodies with a 6 KiB
header, verifying every byte. Payload throughput below counts the body once per echo transaction.

| Reader, KiB | Fixed GET requests/s | Binary echo, MiB/s | Idle live input per connection, KiB |
| --- | ---: | ---: | ---: |
| 4 | 39502 | 702.6 | 9.2 |
| 8 | 39329 | 763.7 | 17.2 |
| 16 | 38528 | 792.5 | 33.2 |
| 64 | 35660 | 794.1 | 129.2 |

Selected 16 KiB: about 74% less idle input memory and 8% more fixed GET throughput, with binary echo
within 0.2% of 64 KiB here. The smaller capacities save more memory but cost bulk throughput. General
I/O reader defaults and HTTP head/body limits are unchanged. Larger messages span refills; one reader
still preserves pipelined input. Valid capacities are 1..65536, checked before socket adoption/bind.

Each size's 64-idle-peer hold returned exactly to its own live-heap baseline after drain/GC; every export
and body-throughput trial did too. The same runtime binary served all arms. Earlier attempts refused
host load above the guard; this recording began at one-minute load 2.99 and ended at 4.75, including its
own client/server work. No test suite ran during timing. These short macOS loopback comparisons do not
establish cross-platform or deployment capacity. Baseline source snapshots and hashes pin the comparison.

The required fast tier passes, including 634 HTTP checks. New cases cover one-byte and larger input
readers, coalesced chunked/persistent requests, invalid options, typed clients, export bounds down to one
byte, empty/limited queries, HEAD, invalid rows, deadlines, cleanup and every-allocation GC. Independent
HTTP/SQLite clients also check full 16 KiB batches split through long UTF-8 names, persistent reuse,
concurrent updates and shutdown. An intentional close with unread pipelined native input can reset the
peer and lose a queued response; small-reader fixtures separate that documented best-effort rejection
case from complete-input pipeline delivery. No runtime change or native adapter was needed.

## Persistent HTTP throughput and slow-client retention (2026-11-07, M3 Max, macOS arm64)

Measured the existing HTTP libraries without changing their implementation. Same-host Python asyncio
clients, three rounds of three-second intervals after warm-up, reversing case order in alternate rounds.
Every completed response was checked. The fixed route serves 1 KiB; the SQLite example has 100 seeded
counters and retains its per-request database/statement work. Medians below; p95 is the median of each
round's p95, including connection setup when closing each request. No request pipelining in these timings.

| Response / connection policy | Clients | Requests/s | p95, ms |
| --- | ---: | ---: | ---: |
| 1 KiB fixed, persistent | 1 | 15721 | 0.069 |
| 1 KiB fixed, close each | 1 | 4923 | 0.172 |
| 1 KiB fixed, persistent | 8 | 35626 | 0.224 |
| 1 KiB fixed, close each | 8 | 11912 | 0.734 |
| SQLite one counter, persistent | 1 / 8 | 7526 / 9210 | 0.148 / 1.009 |
| SQLite 100-row JSON list, persistent | 1 / 8 | 3324 / 2022 | 0.326 / 4.924 |
| SQLite 100-row NDJSON, persistent | 1 / 8 | 1548 / 894 | 0.665 / 10.118 |

Reuse gives 3.19 and 2.99 times the fixed-response throughput. The eight-client persistent trials range
35163..35669 requests/s, using about 1.12 server CPU cores and 0.67 client cores. List/export throughput
falls at eight clients; NDJSON performs one JSON/source/framing/write path per row. These measurements
do not isolate a single cause. Bounded row batching is a better next experiment than replacing readiness
or the scheduler. The unchanged executable was used throughout. Load began at 2.44 and ended at 3.89 on
this 16-core host, including the benchmark's own work. These short loopback results are not network or
production capacity claims; longer runs and Linux/Windows remain unmeasured.

A separate listener provided measurement control. A benchmark-only C procedure invoked the runtime's
post-collection census; RSS and CPU came from macOS libproc, with Mach CPU ticks converted through the
host timebase. Census/control work stayed outside throughput timing. All limits were explicit: 64 admitted
connections, 1000000 requests each, 30 s idle/write budgets, 300 s connection lifetime, 16 KiB producer
chunks and 128 MiB output-body bound. This raised the ordinary budgets for measurement, rather than
measuring accidental idle expiry. Slow readers used 8 KiB receive buffers and consumed 256 wire bytes per
50 ms, pausing client transport read-ahead. Each hold lasted three seconds before disconnect and drain.

| Held workload | Connections | Post-GC live heap, MiB | After drain, MiB |
| --- | ---: | ---: | ---: |
| No peers | 0 | 2.915 | 2.915 |
| Idle persistent | 16 / 64 | 4.934 / 10.989 | 2.915 |
| Slow streaming, 8 MiB source each | 16 / 64 | 4.759 / 10.239 | 2.915 |
| Slow streaming, 64 MiB source each | 64 | 10.158 | 2.915 |
| Slow fixed, 8 MiB body each | 16 | 132.939 | 2.915 |

All throughput and held workloads returned exactly to their own live-heap baseline after drain and GC.
Five repeated 64-peer idle/stream holds accumulated no reachable request/source state. Streaming memory
stayed near 10.2 MiB for 64 clients when configured total payload rose from 8 to 64 MiB each. Production
stopped at roughly 0.5..0.6 MiB per client in these socket/window conditions, so the full source was not
prefetched. Kernel socket queues are outside these heap/RSS figures. Idle input costs about 129.2 KiB per
connection: a 64 KiB reader and its pending 64 KiB scratch, plus state. The 64 idle peers consumed median
0.178 s CPU per three-second hold, against 0.009 s with none, about 6% of one core.

RSS did not return to startup size. A further 20 idle and 20 streamed waves returned to the same heap
baseline every time, with five file descriptors after drain and all 1280 stream sources closed once.
Native malloc in-use stayed around 2.3..2.5 MiB; RSS settled around 81 MiB idle and 102..103 MiB streamed.
The heap keeps its grown capacity, and native allocation/thread caches also contribute to resident size.
Three fixed-body waves left 313 MiB RSS with only 2.917 MiB live heap; after an explicit allocator-pressure
probe and another census, RSS was 56.6 MiB. The pressure API reported zero released bytes, so the evidence
is the observed RSS change, not its byte return. No runtime trimming change follows from this experiment.
The tests found no accumulating reachable HTTP state; they do not exclude every native leak or workload.

Healthy one-client fixed traffic measured 15710 requests/s alone, 15668 with 16 slow streams and 15779
with 48, all with p95 about 0.068 ms while admission slots remained available. At the full 64-peer cap,
a healthy connection stayed queued: releasing one slot after 0.5 s allowed completion at 0.516 s. With a
separate two-second write budget, all 16 slow sources closed after 2.000..2.001 s from source creation;
live heap returned to baseline while clients were still open. This is an observed cleanup bound under the
measured scheduling conditions, not a real-time guarantee.

Next experiments: batch NDJSON rows within the existing chunk bound; compare smaller HTTP reader
capacities before changing defaults; repeat on other platforms and with a separate load generator.
The current required fast tier, raw-record invariants and publication scan pass.

## HTTP headers and the final response buffer (2026-12-11 and 12, macOS arm64, against c25f5948)

The parser scans field values in place. The encoder checks names and values as strings and copies the lines
directly into the final buffer, reserving space for the body bytes it will send. A stream reserves none.
In eight alternating rounds, 40,000 small JSON responses with three fields took a median 28.3 ms before,
22.2 with the string copies removed, 26.1 with only the second buffer removed and 19.9 with both changes.
Parsing 20,000 GETs and encoding the replies took 35.4 to 30.9 ms.

In the SQLite example, 15,000 in-memory health requests took 16.6 to 14.6 ms. Over loopback, 2,000
requests on 40 connections took 69.0 to 65.8 ms for `/health` and 90.3 to 92.0 ms for `/counters/hits`.
The ranges overlapped for both. There was no clear gain on the database route.

## Shared HTTP response metadata (2026-11-18, Apple M3 Max, macOS arm64, against the preceding commit)

A response has one struct for status, ordered fields, its body and the close flag. The body holds a
buffer view directly or a stream body that pairs framing with its source. Adding a Date field and
forcing connection close both preserve the body as-is. The encoder and sender handle the body kind.
Both public constructors keep their signatures, and the representation's typing rules stay private.

Seven alternating runs of 160,000 responses each took a median of 106.5 to 105.2 ms for buffered
construction, close-after and encoding, and 271.0 to 271.7 ms for streamed construction, close-after
and writing a single chunk to a buffer. Typed request and stream clients still cost 7,146 and
3,640 inferences, respectively.

## Streaming responses and persistent HTTP connections (2026-11-07, M3 Max, macOS arm64)

Compared with the preceding complete-body, one-response connection path, responses can now pull bounded
chunks from a single-use Shen source. Explicit lengths require exact completion; unknown lengths use
chunked framing and emit the terminal chunk only on successful EOF. Header validation and one primed
chunk precede output. Short writes drain before another producer call, and one write deadline covers
production and output. Sources close exactly once on every path; cleanup failures retain prior errors.
HEAD/bodyless responses close without pulling, and saved sources never replay captured resources.

The listener retains one input reader per connection and dispatches complete requests sequentially,
including pipelined bytes. Request count, idle time and total lifetime are bounded. `deadline.within`
caps phase budgets without renewing the connection budget. The one-request helper remains available.
Any malformed body or failed output ends reuse; idle expiry sends no speculative response. Shutdown
observes idle workers in bounded waits, lets active responses finish during grace and cancels remaining
socket work. Statistics still count connections. All code stays in optional Shen libraries, over our
own I/O and existing threads/FFI; no runtime or native parser adapter was added.

The counter application streams up to 100 SQLite rows as NDJSON, retaining one encoded row and closing
its statement/database on HEAD, completion and failure. Slow exports can hold a read lock until their
write budget is observed; this example does not introduce WAL or pagination. An independent HTTP/SQLite
run verified streamed exports, repeated fixed/HEAD/chunked replies on one socket, 32 atomic increments,
persistence and shutdown with stalled request bodies. A separate wire client checked pipeline boundaries,
request/idle caps, application close policy, producer failure, timeout truncation and exactly-once cleanup.
These are correctness checks, not throughput or allocation comparisons.

The required fast tier passes, including 596 HTTP checks and injected-clock phase-cap cases. Coverage
includes managed short writes, early/late length errors, byte/chunk limits, cleanup errors, typed clients,
stale images, every-allocation GC, native pipelines and controlled shutdown. The guide, dedicated
streaming reference, server references and runnable examples were rendered and checked. Cross-platform
execution remains CI's responsibility; no new platform ABI or instruction was introduced.

## JSON literal inference (2026-11-19, Apple M3 Max, macOS arm64)

Bare Booleans, null and empty objects gained a second type while their bindings were open, multiplying the
combinations a later JSON object had to check. Booleans widen where `json.value` is expected. Bare null and
`[object]` use the same expected type, with `json.from-null` and `json.empty-object` for early bindings.
Nonempty object construction and member-list patterns retain their inference rules.

With the same executable, resetting the count after loading `json`:

| Workload | Before | After |
| --- | ---: | ---: |
| 4 Boolean fields | 46,980 | 3,361 |
| 6 Boolean fields | 265,592 | 5,661 |
| 8 Boolean fields | Limit | 8,561 |
| 12 Boolean fields | Limit | 16,161 |
| 2 null fields | 7,488 | 1,163 |
| 4 null fields | 54,214 | 1,941 |
| 8 null fields | Limit | 4,025 |
| 16 null fields | Limit | 10,305 |
| Rejected chain with 12 bare nulls | Limit | 33,019 |
| 4 empty object fields | 59,382 | 1,941 |
| 6 empty object fields | 337,029 | 2,895 |
| 8 empty object fields | Limit | 4,025 |
| 16 empty object fields | Limit | 10,305 |
| Rejected chain with 12 bare empty objects | Limit | 38,497 |

The successful null and empty-object counts use the typed constructors. The JSON tests round-trip eight-field
objects and cover direct literals and object and null patterns. The growth test checks both rejected chains.
Eight nonempty object fields still took 13,049 inferences after guarding the empty literal.

## JSON values and chunked HTTP bodies (2026-11-07, M3 Max, macOS arm64)

- Promoted the complete-input JSON decoder to `lib/json.shen` and made the earlier example delegate to
  it. Added encoding, typed values, strict UTF-8/escape checks, ordered objects, duplicate-key rejection,
  explicit byte/depth bounds and exact integer conversion. Numbers retain their original tokens, including
  large values, negative zero and exponents, with no Shen-reader or implicit real conversion. The encoder
  also validates native-number output and refuses non-finite values and malformed value structures.
- Added a managed buffer builder with geometric capacity growth under a byte limit. Append copies its
  source; finish transfers storage and seals the builder. It serves JSON output and chunked bodies without
  repeated prefix concatenation. An image test exposed a Shen-specific tag mistake: a vector whose first
  field names a bound function uses it as a printer. The builder now uses a separate unbound record tag.
- HTTP accepts a single chunked coding, rejects CL/TE ambiguity, duplicate/reordered chunked coding and
  unsupported combinations, checks hex sizes before multiplication/allocation, validates token/quoted
  extensions and stores trailers separately. Protected or hop-by-hop nominated trailers are rejected.
  Decoded bytes, size lines, metadata and trailers have independent limits; one body deadline spans them.
  Failure remains terminal, preserves decoded progress/native details and releases accumulated payload.
- `io.peek-up-to` waits for availability and bounds the owned span it copies. Short chunk-size lines can
  inspect 64 bytes instead of copying the whole queued body or waiting for a full lookahead buffer.
  Bounded request bodies still finish in memory; streaming request/response APIs remain separate work.
- The SQLite example now uses the public JSON encoder throughout and accepts bounded JSON PUT bodies
  over fixed or chunked framing. It validates the media type, one integer field and its application range,
  uses parameterized transactional writes, and keeps malformed input from changing stored values.
- All 88 JSON checks and 497 HTTP checks pass, including typed builders/options, foreign storage, partial
  native failures, every small transport split, metadata limits, native loopback, images and GC before
  every allocation. The full fast tier passes. Independent checks cover 256 JSON decode/encode cases with
  number/string distinctions, the earlier 256-case example oracle, 32 HTTP wire cases including a chunk
  larger than the reader buffer, and JSON updates, persistence and concurrent SQLite operations.
- JSON has its own rendered reference linked from the guide; the HTTP, buffer and I/O references and
  application instructions describe the new contracts. Twelve documentation examples, the example launch
  and seven curl commands, rendered links and publication checks pass. This adds no runtime or C code
  and makes no comparative performance claim.

## Bounded HTTP admission, shutdown and a SQLite application (2026-11-07, M3 Max, macOS arm64)

- Added `lib/http-listener.shen` above the one-request handler: one supervisor owns the listener and
  registry, a configurable cap bounds workers, and each worker publishes one completion after cleanup.
  Admission waits in the existing OS backlog when full. Immutable snapshots retain aggregate counts,
  without keeping a growing history of completed connections. No runtime primitive or C adapter was added.
- Shutdown closes the listener, drains within one absolute grace budget, then flags remaining socket
  operations for cancellation. The endpoint owner closes its descriptor after returning from poll, so
  another task cannot close and reuse it during a native wait. Partial progress survives cancellation;
  replacing a deadline does not clear the cancellation flag. Supervisor waits use native sleep/poll
  intervals, with no spinning, channel, general task framework or new synchronization ABI.
- `http.wait` has its own bounded budget and reports pending work honestly. A handler or foreign call
  can outlive grace; it finishes cooperatively before worker completion. The runtime's catchable interrupt
  belongs to the REPL, while scripts terminate on SIGINT, so the runnable application uses an explicit
  local shutdown command. Signal-driven graceful shutdown remains separate work.
- `example-apps/sqlite-http/` is a persistent JSON counter API using public libraries, parameterized SQL,
  one SQLite connection per request worker and transactions for atomic increments. It has a quiet source
  loader, bounded lists/bodies, HEAD/method rules, database cleanup and a local POST shutdown endpoint.
  Application routing/schema/lifecycle stay in the example, with reusable admission in the library.
- All 64 new checks pass: 41 listener/cancellation/failure cases, a typed client, 20 application/rollback
  checks and 2 image/GC checks. The expanded test-http has 311 checks and the full fast tier passes.
  The independent Python HTTP/SQLite test verifies routes, 32 concurrent increments without lost updates,
  persistence across restart, a stalled body during stop and the real CLI's shutdown command. This is
  correctness evidence, without a comparative throughput claim. CI inherits these cases through test-http.
- The bounded-server API has its own rendered page linked from the guide; the application has launch,
  route and test instructions beside its source. Documentation examples, links and publication checks pass.

## Complete HTTP requests, bounded bodies and responses (2026-11-07, M3 Max, macOS arm64)

- Added `lib/http-request.shen` for a strict HTTP/1.1 origin-form/OPTIONS-star subset: owned metadata,
  ordered repeated fields, exactly one valid Host, bounded decimal Content-Length and explicit rejection
  of duplicate lengths, transfer coding, expectations, upgrades and ambiguous framing. Header limits
  include line lengths/counts. Body readers fill one bounded allocation and return a new complete request,
  preserving unread suffixes and remembering failure rather than restarting a partial protocol body.
- The largest fixnum exposed overflow in the kernel mod helper used to derive decimal bounds: it doubles
  a divisor past that range. The parser splits the rare large-bound calculation at 2^60, then checks each
  digit before multiplying. Max-length metadata and the immediately larger value now succeed/reject
  predictably without overflow. No arithmetic primitive or runtime change was needed.
- `lib/http-response.shen` validates all application fields before producing owned wire bytes. It supplies
  Content-Length and Connection: close, suppresses HEAD payloads, omits length for 204/304 and uses zero
  for 205. Framing fields and CRLF/control injection are rejected. Descriptions borrow body views until
  encoding; encoded output owns its bytes, including when the original source was read-only foreign memory.
- `lib/http-server.shen` handles one request on an owned socket with fresh absolute head/body/write
  budgets. It reads the bounded body before dispatch, sends an empty rejection or pre-output 500 on
  application failure, and never appends a second response after partial output. Original failure remains
  primary if sending a rejection or closing also fails. A native seconds clock and a Shen UTC formatter
  add Date when absent, with no locale or C tm-layout dependency. `tools/http-echo.shen` is the runnable
  echo/health example. There is no accept loop, task pool, chunked coding or connection reuse yet.
- `make test-http` passes 247 checks: 197 parser/body/response cases including every small transport
  split, 46 native connection/ownership/Date checks, a typed client and 3 image/GC/type checks. Cases
  include malformed/smuggling heads, binary bodies, truncation, HEAD/bodyless statuses, handler failure,
  partial output, foreign ownership and every-allocation GC. The independent standard-library HTTP client
  passes 19 wire cases, including slow input and rejection before a promised body is sent.
- The full fast tier, examples, rendered guide links and publication scan pass. CI and the Linux source
  tarball suites run test-http, with native cases explicitly skipped on static builds. The public API
  reference lives on docs/http.md, linked from the guide; pure parsing and encoding stay FFI-independent.

## HTTP head framing and operation deadlines (2026-11-07, M3 Max, macOS arm64)

- Added `lib/http-head.shen`: capture one CRLFCRLF-terminated block over our I/O reader, with an
  explicit 4..1048576 byte limit, one fixed accumulator and delimiter state carried across chunks.
  It scans incoming bytes once and leaves body/next bytes in the reader's one queue. New
  `io.peek-some` exposes the available span after waiting only for some input, avoiding a wait for
  a full buffer. Captures own their bytes and the accumulator is dropped on completion/failure.
- This is framing, not request syntax or HTTP body-length validation. Bare LF, CR without LF and
  inappropriate controls are rejected, but request lines, field names, Host and CL/TE semantics
  remain a complete parser's job. EOF inside a partial head is an error; failure is terminal for
  the capture. `tools/http-head-capture.shen` owns a connection for one timed capture and closes it;
  it sends no response and is not an HTTP server.
- `lib/deadline.shen` keeps one absolute millisecond endpoint with an injectable frozen clock.
  `lib/clock.shen` uses existing FFI for CLOCK_MONOTONIC (Linux/macOS) or GetTickCount64 (Windows),
  with integer millisecond conversion and no runtime change. Saved budgets reload stale. One task
  owns the budget and clock state. Clock resolution and scheduling do not provide a real-time bound.
- Socket policy checks that same budget before native attempts, on every poll slice and before FIN.
  Partial progress does not renew it. Timeouts keep the existing structured I/O result shapes with
  domain timeout and acknowledged totals. Reader timeouts are transient; a fresh budget permits
  retry. Writers retain their suffix for explicit retry, and full close performs cleanup despite
  expiry. A private backend-context slot holds the policy cell; ordinary endpoints default empty.
  Files, DNS/connect/accept, arbitrary blocking calls and cancellation are outside this deadline API.
- The new suites pass 17 fake-clock checks, 131 HTTP framing checks, 23 native timeout/progress
  checks, a typed client and 3 image/GC/type checks. Four core regressions also verify that a pending
  timeout behind queued input is reported before a later retry; consuming the prefix cannot discard it. HTTP checks cover every small-header split and
  truncation, limit boundaries, body preservation, invalid controls, transport errors and the total
  budget at completion. Native tests cover retries, timeout progress, flush retention and cleanup.
  An independent Python TCP probe passes normal, oversized and continuously slow input cases.
- The full fast tier, guide examples/rendered links and publication scan pass. Existing `test-io`
  includes these suites on every CI platform; managed cases run on static builds and unavailable
  native cases explicitly skip. HTTP framing and deadlines have separate pages linked from the guide.

- **Four found by a review of the HTTP libraries (2026-11-10),** each with a check that failed before. A second
  request that arrived in the same read as the first got past `HeadLimit`: `grammar.read-from` let a parse see all
  the reader already held, and bounded only later fills, so the bound now caps what is already buffered too, for
  every caller of `grammar.read-within`. A head already queued was parsed after its head budget expired, as only
  the socket's deadline was set, and no read needed the socket; the budget is checked first, giving 408. A body
  read stopped by an exception remembered progress 0, and keeps what it had read. And a deadline that expired
  during a producer's callback took the place of the producer's error, which stays beside it now.
