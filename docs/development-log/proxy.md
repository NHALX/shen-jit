# Sockets, deadlines and the fault proxy

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## `clock.monotonic` on Windows from the performance counter (2026-12-07, Windows 10 on a Ryzen 5 5600X, against `GetTickCount64`)

- `fault-proxy`'s `test_duplicate` failed once on Windows: three copies of a datagram, due 0, 20 and 40 ms after it
  came, spanned 19.3 ms. Repeated 150 times, 40 runs sent the third copy with the second, about 20 ms after the
  first. A log of each send's clock reading showed why: `clock.monotonic` read 0 at the datagram, and 47 after a
  poll of 20 ms by the performance counter, so both copies were due. It read `GetTickCount64`, which is updated at
  the system's clock tick, put off while the system idles: sampled against the performance counter for 2 s, it
  ran 0 to 31 ms behind in a busy loop and 0 to 16 ms with sleeps between reads, so a deadline could expire that
  much early.
- It now reads `QueryPerformanceCounter` and `QueryPerformanceFrequency`, as `get-time` already did there, in whole
  milliseconds as on POSIX: two calls through the FFI in place of one, 97 to 101 ns a reading against 24 ns for
  `GetTickCount64` alone, nothing beside the tens of microseconds a request takes through `fault-proxy`. The 150
  runs then sent no copy early, each at 1.2, 20.2 to 20.7 and 40.3 to 40.7 ms. `docs/deadlines.md` had said the
  tick count's resolution was 10 to 16 ms, which this lag exceeded.
- A wait still ends at a tick: through `fault-proxy`, a 20 ms UDP delay took 15.9 to 34.0 ms with the old clock,
  median 31.8 of 60, and 23.7 to 33.0 with the new, median 32.4, in alternation, 6 rounds. None now comes early.
- The Tree-sitter adapter's timeout, `now_ms` in `lib/tree-sitter.c`, read `GetTickCount64` as well, and reads the
  performance counter now. Its `_WIN32_WINNT`, there only so that old MinGW headers declared `GetTickCount64`, went
  with it. Its suite passes on macOS; Windows has no Tree-sitter library to link, so there it compiled with MSYS2's
  gcc 16 under `-Wall -Wextra -Werror`, and `now_ms` alone measured a 250 ms `Sleep` as 254 to 266 ms, its seconds
  those since boot.

## UDP and waits on several sockets in `socket` (2026-12-06, Apple M3 Max, macOS arm64)

- `lib/socket.shen` sends and receives datagrams over the FFI, as it does TCP, with no C of its own. A peer is
  `[socket.address Host Port Raw]`, Raw the sockaddr that `sendto` takes, so that an answer goes to the address the
  datagram came from, with its zone, without reading the text again.
- `socket.udp-resolve` takes the socket, and asks `getaddrinfo` for its family alone. The first address of any family,
  as it took at first, failed for the commonest name: on macOS `localhost` gives `::1` first, and `sendto` from a
  socket bound to `0.0.0.0` said "Invalid argument". A socket bound to `::` cannot resolve a name that has only an
  IPv4 address: `AI_V4MAPPED` would give a mapped one on Linux and macOS, but Windows' IPv6 sockets take only IPv6
  unless told otherwise, so it was left out.
- A buffer for a datagram has a byte at least: macOS's `recvfrom` with none gives 0 without taking the datagram, which
  would read as an empty one for ever. A longer datagram is cut to fit everywhere: POSIX says nothing, and Windows
  says `WSAEMSGSIZE`, taken as a full buffer, where it raised and lost the datagram at first. Saying that it was cut
  would take `MSG_TRUNC` on Linux and `recvmsg`'s flags elsewhere, for what a protocol with a known largest datagram
  never meets.
- Windows says `WSAECONNRESET` at a socket's next read after an ICMP port unreachable. A socket with no peer passes
  over it, as POSIX tells such a socket nothing, and one with a peer, which `getpeername` finds only then, raises, as
  POSIX says `ECONNREFUSED` there. Passing over it on both, as at first, would wait for ever on a connected socket.
  `SIO_UDP_CONNRESET` would turn it off when the socket is made, with `WSAIoctl` for one system.
- A datagram is taken before its address is read, so a peer of no known family, as `recvfrom` gives for a stream, is
  host `""` and port 0, where an error lost what was read.
- IPv6 addresses are written as RFC 5952 says, with an IPv4-mapped one's last 32 bits as IPv4 writes them, which a
  socket bound to `::` sees for IPv4 peers on Linux and macOS, and a zone as its interface's number, which
  `getaddrinfo` reads on all three systems.
- `socket.poll-many` polls a list at once, in slices of 100 ms as the other waits do. `WSAPoll` refuses with
  `WSAEINVAL` a list in which no socket is valid, where POSIX marks a closed number `POLLNVAL`, and refuses events
  other than reading and writing.
- The socket suite has 79 cases and passes on macOS arm64, with a collection every 1000 words too, and so do
  `make test-io test-http`, which load `socket`. The Windows paths (`WSAEMSGSIZE`, `WSAECONNRESET` and
  `getpeername`, `WSAPoll`'s refusal) follow Microsoft's documentation and were not run here.

## What a review of the `fault-proxy` example found (2026-12-06, Apple M3 Max, macOS arm64, against 8f6f22d6)

- Each of these was reproduced against the app as it was, and each now has a case in `test.py` that failed there:
  - a UDP session's upstream socket took datagrams from anyone, so a stranger could answer a client;
  - with `--max-sessions 1`, a reply and a new client in one poll round hung the loop, the eviction having closed a
    socket whose number the new session took;
  - `--reset-after` toward the upstream closed it with a FIN and reset the client;
  - an action a protocol cannot do, such as `duplicate` over TCP, was found at its first match, where an unmatched
    clause asked "track ...? (y/n)" on stdin;
  - a kept upstream connection that the upstream had closed while idle lost the next request;
  - `Expect: 100-continue` waited for the client's timeout, as the upstream's `100` was not read before the body;
  - a `101` left both sides waiting;
  - `run` printed `load`'s values and run time among the JSON lines, and errors had the prefix twice.
- A UDP session's socket is connected to the upstream, which the kernel then filters by, and which reports an ICMP
  unreachable as a receive error. `socket.send` sends nothing for no bytes, and `sendto` with an address fails on a
  connected socket on macOS, so an empty datagram goes out by `send` itself. The upstream is resolved once, as the
  proxy starts.
- The socket clients arrive on comes last in the poll list, as only it opens or closes sessions: what is ready before it
  in the same round is a socket still open. Keeping the closed numbers in a list to skip was the other way, for a
  case that the order rules out.
- Rules are checked as the proxy starts, each action planned once for its protocol, so the TCP and HTTP planners
  refuse what they cannot do, and a predicate that raises is logged and passes.
- A control connection is read in the acceptor's isolate for TCP and HTTP, and is a socket of the poll list with a
  200 ms deadline for UDP, where it was read in the loop that forwards. With 20 idle ones, each UDP datagram waited
  0.8 s until they had all been read, 4.1 s in all, and an HTTP request 3.3 s; now neither waits.
- TCP and HTTP share their supervisor, control and start-up code, and HTTP reads header fields with `http`'s own
  helpers and no longer loads `grammar`. The Shen went from 3441 lines to 3308, with Expect, upgrades and a
  `http_response` event for each response among what was added.
- 2000 requests on one kept connection took 0.2 s, with 16 MB resident. The suite has 30 cases, 23 before, and
  passes three times in a row.

## What a second review of `fault-proxy` found, and what followed (2026-12-06 to 2026-12-07, Apple M3 Max, macOS arm64, against 778e605b)

- Each of these was reproduced against 778e605b, and each now has a case in `test.py` that fails there:
  - an accept that failed ended the acceptor for good, for the front and the control port alike: on macOS a peer
    that resets before its socket is set up fails `SO_NOSIGPIPE` with `EINVAL`, and so does running out of
    descriptors;
  - an HTTP request's body went to the upstream whole before its response was read, so an upstream that answered at
    once and closed, as with a `413`, reached the client as a reset, and one that answered as the body came
    deadlocked;
  - an upstream's reset reached a TCP or HTTP client as a clean close, and `--reset-after` in both directions, or
    `drop`, reset the upstream alone;
  - stop cut every connection at once, where `--shutdown-grace` was said to drain them;
  - `--max-head` was ignored, and a head that never ended, or a kept connection never used again, held a
    `--max-connections` slot for good;
  - a `Content-Length` such as `5, 5` or `+5` framed no body, which was then read as the next request, and a line
    such as `PING` waited for a head that never came before falling back;
  - a UDP `--reorder` dropped the delay and the copies of the actions with it, an evicted session dropped its delayed
    datagrams uncounted, a session whose datagrams were only queued went idle, and `--max-queue` counted datagrams,
    so that 4096 large ones outgrew a 32 MB heap;
  - a delay before a cap of zero bytes was skipped, a synthetic response to `HEAD` had a body, and one with
    `set-status` or `set-header` lost them;
  - errors went to stdout, a repeated option kept its first value, an HTTP route counted only the requests that
    reached its rule, a client that left mid-body was logged as an upstream error, and a control request over 256
    bytes was answered and then reset.
- An HTTP request's body goes out from the wait for its response: each time the upstream's buffer would wait, it
  first moves the body on, with sends that do not wait and what the upstream does not take kept for the next. Expect
  then needs nothing of its own, as the upstream's `100` reaches the client as any `1xx` does. A response that ends
  before the body ends the connection, closed after reading what the client still sends for up to a second: a close
  with bytes unread resets, and the client may lose the response with it.
  - Rejected: a second isolate to send the body, which needs both sockets in two isolates and a way to stop it.
- The acceptor waits 100 ms after `accept` itself fails, and goes on at once after a socket that could not be set up,
  or a peer that `socket.peer-gone?` says went away, as Windows' `WSAECONNRESET` does: with the wait after each, 300
  peers that reset kept a new connection waiting 30 s. On Windows 10, 300 clients that reset before their accept gave
  no accept error with the errno test or without it, and the next connection was served at once, so there the test
  is a precaution; macOS gives such a peer to accept and fails its set-up.
- On stop, each HTTP connection ends at its next request, the supervisor waits up to the grace for connections to
  end, then stops what is left, and kills, after a second, what still runs.
- A TCP connection whose side breaks resets both sides, with no FIN first: a client read the FIN before the reset
  and saw a clean close.
- `--idle-ms`, 60 s by default, ends an HTTP connection that sends no complete head in time; `--max-queue-bytes`,
  8 MB by default, bounds UDP's queue; `--stdin-stop` stops a proxy whose stdin ends, so that one a test started ends
  with it, which it did not when the test was killed.
- Two choices the review had left open:
  - a proxy whose stdout was closed, as by `| head -1`, went on, and logged to a pipe that failed. `pr` buffers,
    and only `fflush` fails, returning `EOF`, which the log had ignored; now the log notes it, and the proxy stops
    as on `stop`, at the next event it logs;
  - a first request whose head was over `--max-head` fell back to raw TCP, and a later one ended the connection.
    One that starts as a request does, with a request line, or a method and a space before its first line ends,
    gets a `431`; other bytes still fall back.
- The trickle. `--trickle BYTES:MS` let one chunk go in each interval, at most `BYTES` of it, over TCP, and over HTTP
  waited only between the pieces of one chunk. With an upstream writing 3 bytes at a time under `4:50`, TCP took
  5.57 s for 340 bytes, where 4.2 s was due; with 60-byte writes every 10 ms under `100:50`, HTTP passed 3113 bytes
  in 0.62 s and TCP in 2.65 s, where 1.51 s was due. Both now let `BYTES` go in each interval, across chunks: 1.72 s
  and 1.60 s for the second. An interval of a stream that the trickle holds back begins where the last one ended,
  so that a wake-up that came late is made up in the next, and one after a pause still begins at its first write:
  the 340 bytes at `4:50` take 4.20 to 4.21 s over either, and 1000 bytes in one upstream write at `10:20` 1.01 and
  1.00 times the time due; no 40 ms carries more than the limit.
  - Rejected: an interval that begins at the first write after the last one ended, as a late wake-up then delays
    all that follows: those 340 bytes took 4.48 to 4.52 s over HTTP and 4.28 to 4.31 over TCP, and at `10:20` 1.18
    and 1.06 times the time due, and 1.55 to 1.56 on Windows 10, where each 20 ms wait came near 31 ms. A case asks
    for the best of three tries within 1.1 times the time due at `10:20`, which that version fails at 1.16 to 1.19
    here and 1.56 to 1.58 on Windows.
  - On Windows the case asks for 1.35, as a wait of 20 ms ends at a tick of 15.6 ms, 23.7 to 33.0 ms with the
    performance counter's clock. `--trickle 10:20` took 1.00 to 1.02 times the time due there, 12 tries each over
    TCP and HTTP, and tries in a busy hour reached 1.26. Asking for 1 ms ticks with `timeBeginPeriod` was tried and
    rejected: `WSAPoll` and channel waits then returned early, at 0 ms for 4 and 16 for 20, so the proxy would spin
    until its time came.
- A TCP direction under `--trickle` or `--delay` whose client had stopped reading polled with no wait once its
  write time had passed, as the timer still counted it: 0.8 s of CPU in 3 s. A direction waiting for its socket now
  has no timer: 0.01 s.
- UDP at the same rate from 1 and 200 sessions: 200 cost 47 to 78 µs of CPU a datagram, one 9 to 24, and from 30k
  datagrams a second 200 lost a quarter and more, 37% through at 60k/s, where one lost none. `sample` put 1827 of
  about 2100 samples in the kernel's `poll` over 202 descriptors, called once a datagram. A socket found ready now
  gives up to 64 datagrams in a round, each after a poll of it alone: 200 sessions pass 60k/s with none lost, at 9
  to 38 µs a datagram, and the burst that passed 11061 of 20000 passes them all. A datagram read in the drain can
  evict a session whose upstream's reply waits unread, which a round had read first: a session that is closed now
  passes on what its upstream had sent.
- The receive buffers. A datagram that arrives while the buffer is full is dropped before the proxy's rules see it:
  on Windows 10, 200 datagrams of 1000 bytes sent at once lost 25 to 47% in the kernel. `socket.receive-buffer` sets
  `SO_RCVBUF` and gives what the system reports, and each of the proxy's UDP sockets asks for 4 MB, halving to
  256 KB while refused. Bursts of datagrams of 1000 bytes, sent at once, against the build before, alternating:
  - on the M3 Max, the client's bursts of 200, 1000 and 4000 all arrived before and after, and an upstream's
    burst of 4000 lost 291 and 468 before, none after;
  - on Windows 10, whose default holds about 64 KB, the client's bursts lost 70 and 132 of 200, 422 of 1000 and
    1694 to 1758 of 4000, and the upstream's 108 and 137 of 1000 and 680 to 688 of 4000; none after.
  Linux takes at most `net.core.rmem_max`, 208 KB by default, so there it gains nothing unless that is raised, which
  the README says; macOS refuses more than `kern.ipc.maxsockbuf`, 8 MB by default. A case holds the loop for 500 ms
  with a rule while 1000 such datagrams arrive each way: the build before read 763 of 1001 from the client here and
  67 on Windows, and the new build all, on both. It does not run on Linux. The case of the queue's bound in bytes
  sends its 200 datagrams in tens, 10 ms apart, under a 5 s delay, so that the kernel's buffer plays no part.
- `--stdin-stop` on Windows, which it refused, as `WSAPoll` takes no stdin. The watcher peeks at a pipe there with
  `PeekNamedPipe`, in the same 100 ms slices, which fails once the writer has closed it, and reads anything else, a
  file, `NUL` or a console, as macOS reads a terminal. Its case runs on Windows too, where a closed pipe, a line
  `stop` and stdin from `NUL` each stop the proxy.
- CI. `test-fault-proxy` was in `test-libs` but in neither CI's list of suites nor `tests/linux.sh`'s, so the suite
  had never run on Linux, and on Windows only by hand; it now runs in both. In Debian bullseye containers, as CI's
  Linux jobs use, with Python 3.9, arm64 passed every case, and x86-64, which Docker runs here through Rosetta,
  failed the case that runs out of descriptors under `ulimit -n 64`, two ways. Once a connection's socket to the
  upstream ran out before an accept did, as the threads went, and the proxy logged that and no accept error: the
  case takes either, as either is the limit met. And Rosetta killed the proxy, as it opens `/proc/cpuinfo` for each
  thread that starts: the case skips that part under Rosetta, which it finds in `/proc/self/maps`, so that
  `make test-linux` passes. Native x86-64, as in CI, has no such step.
- The delay queue. A delayed datagram went into one list, sorted, walked from its start, so that under a fixed delay
  each went past all those queued, to the end. It is now two lists: a front, from which datagrams leave, and a back,
  in reverse, that takes those due no sooner than the front's last, at its head when they come in order. CPU a
  datagram at 10k a second, against the build before in alternation, two runs each, on the M3 Max: with
  `--delay 300`, about 3000 queued, 38.5 and 39.5 us, now 22.0 and 23.5, where no delay takes 18.5 to 21.5; with
  `--delay 1000`, the queue at its bound of 4096, 64.7 and 69.6, now 42.7 and 48.8; with `--jitter 0-300`, 33.0 and
  33.5, now 25.0 and 28.5. A case sends datagrams delayed by their first bytes, some due before those queued and some
  between, and ten due together at each end, and checks that they leave in the order due, those due together in the
  order they came. Both builds pass it, and it fails with either list's comparison reversed.
- Faults on the request. An HTTP rule's action went to the response alone. `(proxy.request Action)` gives the
  request's bytes, head and body, a delay, a jitter, a trickle, a cap or corrupted bytes on their way to the
  upstream, and `--dir c2u` or `both` puts the CLI's six such flags there. The head leaves through the pump that
  sends the body, under a writer of its own, while the response is read, so that an upstream that answers early, as
  with a `413`, is heard while a trickle holds the rest. On kept connections, 2000 requests a run, against the build
  before in alternation, three runs each, on the M3 Max, a GET took 69 to 73 us and a POST of 4 KB 70 to 72, with
  either build. A trickle on a request of 551 bytes put 250 and 1101 ms between the first byte and the last at the
  upstream, for 100 bytes every 50 ms and 10 every 20, where 5 and 55 intervals are due. A case checks a delay, a
  trickle, a corrupted byte in the body and both caps on the request, a delay each way, an early `413` under a
  trickle that would take 11 s, and that `proxy.request` refuses response edits and itself.
- A simpler command line. Each of `udp`, `tcp` and `http` had its own parser of flags, the first two carrying 10 and
  8 values by position, and each repeated the flags they share. One table now says what each flag is, what value it
  takes and which commands take it, the flags become a list of keys and values, the last given first, and each
  command's rules are built from that in a fixed order. `main.shen` went from 328 lines of code to 209, with the
  same messages for each error tried. It fixed what the README said and `http` did not: the last of a flag given
  twice wins. Over HTTP `--delay 100 --delay 200` waited 300 ms, `--jitter` given twice added up too, and two
  `--path` flags made a route that nothing matched. A case checks the last `--path` and `--delay`.
- One planner of faults on bytes. The HTTP planner repeated the TCP planner's clauses for delays, trickles, caps and
  corrupted bytes, threading 15 values through each. It now plans only the response's edits, and the TCP planner the
  faults on the response's bytes, as it does the request's, so an HTTP plan holds two stream plans, 9 elements where
  it had 14, and one function makes the writer of either. That saved 11 lines of code, not the 35 guessed: the edits
  keep their clauses, and splitting the steps takes three small definitions. An HTTP request's logged action names
  the edits, then the faults on the response, then those on the request.
- One state for a stream's faults. TCP's direction, HTTP's response writer and HTTP's request pump each kept the
  delay, the trickle's interval, the caps and the corrupted bytes in fields of their own, with the cap, the
  trickle's allowance and what a cap lets through written twice or three times. A struct in `core.shen` now holds
  them, with the functions that read them, and each of the three holds one; the writers' ends at a cap are one
  function. That saved 54 lines of code, and the app is 3139 where it was 3323 before the command line's table, 5.5%
  fewer. Against the build before the three in alternation, three runs each, on the M3 Max: 64 MB each way through
  TCP and two responses of 32 MB over HTTP, with no faults and with a trickle of 1 MB that never holds bytes back,
  ran at 1864 to 2701 MB/s, and the old build at 1928 to 2688, alike within runs; a kept connection took 68 to 77 us
  a request with both; a trickle on a request was as late as before to the millisecond.
- A delay on each byte over TCP. A TCP direction's delay held only its first bytes: with `--dir u2c --delay 100`,
  three round trips on one connection took 101, 0 and 0 ms. Each chunk read now waits in the buffer until the delay
  after it came, and the end of the stream until the delay after it, as a link's latency would: 103, 101 and 101 ms.
  A direction holds at most `--max-buffer` bytes, so under a delay it carries at most that many each delay: 64 MB
  through `--delay 10` came at 21.9 MB/s with 256 KB, where 25 is allowed, and 308.6 with 4 MB, of 400; the build
  before sent it at 814 and 939. Without a delay, 64 MB each way through TCP came at 1600 to 2781 MB/s, and before
  at 1773 to 2730. A case checks round trips on a kept connection, that a pause of 150 ms in the stream stays, and
  that the end follows the bytes; the build before fails it.
  - Rejected: the end timed at the stream's end. One whose sender had ended while bytes waited for a receiver that
    did not read then asked poll to wait for a time already past, and spun, with no faults at all, as another
    agent's review found: with 6 MB from a client that then half-closed and an upstream that read nothing, it used
    0.14 s of CPU in 0.5 s here and all of it on Linux arm64. The end is a time only once no bytes are left to send,
    and a case checks that such a direction, or one waiting to write, does not spin; at 1.5 MB, as the review had
    it, the sockets to the upstream took all the bytes on Linux, and the spinning version passed there.
- A shorter suite. Four cases took 14.5 of the suite's 38.5 to 38.8 s here, most of it waiting. The two trickle
  cases run their TCP and HTTP halves at once, one paces 1536 bytes at 100 every 50 ms where it paced 3072 at 200
  every 100, the request faults are delayed 150 ms where they were 300, and the case that a direction waiting to
  write, or to end, does not spin runs its three proxies at once and measures each over 0.5 s where it measured 1 s,
  with the bound on CPU halved too. A build without the guards that case checks uses 0.14 s of CPU in that time, and
  the fixed one none. The four take 6.6 s, the suite 30 to 31.
- A reset that waits for its bytes. A reset after bytes, by `--reset-after` over TCP or on an HTTP response or
  request, came 15 ms after the last of them went into the socket, and dropped what the socket had yet to send, so a
  reader that had not read for a while lost them. With a reset after 384 KB and a reader that waits 0.3 s, the
  reader got its buffer and the reset: 4 to 6 KB on Linux arm64, and about 310 KB on macOS, which gives a reader
  320 KB whatever it asks for. `socket.unacknowledged` says how many bytes the other end has not acknowledged, from
  `SIOCOUTQ` on Linux and `SO_NWRITE` on macOS, and a reset now waits until none are, asking every 2 ms, for a second
  at most. Windows does not say, and waits 15 ms as before. The reader now gets all 384 KB, each way, and one that
  reads at once sees the reset 2.3 to 2.6 ms after the last byte, where it came 16 to 18 ms after (macOS, M3 Max,
  against the build before, two runs of 20 each). A case checks the three, and the build before fails each, in four
  runs of four on Linux arm64 and six of six here. It uses 384 KB because 64 KB fits in macOS's reader, and past
  1 MB the proxy cannot put it all in its socket while the reader waits, so both builds passed; at 512 KB the build
  before passed one run in four here.
- Cases also run the matchers, actions and flags no case used, `--help`, pipelined requests and HTTP over IPv6; all
  of it worked, and builds with planted bugs fail them. The suite kills the proxies a failed case leaves, as one held
  the executable open on Windows, so that the next build could not write it. It has 52 cases, takes about 31 s here,
  and passes here and on Windows 10, where the reset's case skips; those up to the reset's passed in Debian bullseye
  containers on Linux arm64 and x86-64 too.

## `fault-proxy`'s HTTP transcripts (2026-12-07, Apple M3 Max, macOS arm64, against a224fca2)

- `--transcript FILE` writes each HTTP exchange as a line of JSON when it ends, as the plan for version 1 had it,
  where the log holds a request's method, target and action, and its response's status and byte count, alone. A
  line holds the request as the client sent it and the response as the upstream sent it, before the rule's edits
  and faults, so that the log says what the proxy did and the transcript what each side said, and a replay server
  can answer from it. Heads and bodies are their bytes, bodies as framed, chunk sizes and trailers included, as
  the proxy passes chunked bodies on without decoding them: as text where they are UTF-8, and in base64 where they
  are not, since `json` refuses a string that is not UTF-8. A body is kept up to `--transcript-body` bytes, 64 KB
  unless asked, as a connection holds its exchange's two bodies until it ends; a cut that would split a character
  leaves it out, so that a text body cut short stays text. A response whose body was not read to its end has
  `incomplete`. A body read to its end is whole though a cap kept part of it from the client: a forwarder whose sink
  stops at the body's last bytes says `unsent`, where it said `stopped`, so that a 100-byte response that came in
  one read under `--close-after 60` is recorded whole.
- The connection's isolate keeps the tape and sends the record, encoded, to the supervisor, which writes it as it
  writes the log, so that the lines of many connections never mix. Without `--transcript` a connection keeps
  nothing: 3000 requests on a kept connection, each answered with 4 KB, took 76 to 79 µs each with this build and
  the build before, two runs of each. With it they took 102 µs, and a body of random bytes, in base64, made a line
  of 5.7 KB.
- A case checks a chunked request, a binary body and a text one under a response edit, a scenario's request edit and
  its own response under a limit that cuts a character, a cap that ends a response early, and that a TCP scenario
  refuses a transcript. It reads the transcript as UTF-8, as Python on Windows reads a file in the locale's
  encoding. Builds with planted bugs fail it: a response head recorded after its edits, a cut that keeps the split
  character, base64 digits off by one from 52 on, and a body read whole marked incomplete.

## `fault-proxy`'s scenario options checked at start (2026-12-07, Apple M3 Max, macOS arm64, against a224fca2)

- A scenario's rules were checked as the proxy started, and its options were not, though the flags that give the
  same values are: `[max-head 3]` sent every request on as raw TCP, `[idle-ms -5]` ended a connection after its
  first response's head, and a misspelled key, as `[max-conections 8]`, did nothing and said nothing. Each option is
  now checked as the proxy starts: a key its protocol takes, with a value of the kind and in the range its flag's
  entry in `flag-info` gives, so that the flags and the options share one table. `run-cli` passes on only the flags
  that are options, as the rest make the rules, and that only an HTTP proxy writes a transcript is that a TCP or UDP
  proxy takes no option `transcript`. The rules case checks nine bad options and an option at an end of each range
  for each protocol, and the build before starts with each bad one.

## `fault-proxy replay` (2026-12-07, Apple M3 Max, macOS arm64, against a224fca2)

- `fault-proxy replay LISTEN TRANSCRIPT` answers as the upstream a transcript recorded did, without it: each request
  gets the next response recorded for its method and target, and the last of them again once they are used, or a
  404. It is an HTTP proxy, whose rules plan each request as before, and `replay-answer` puts the response the
  replay gives in the plan, with the recorded response's bytes, so that the connection's worker sends it as it sends
  a synthetic response: the framing, keep-alive, a request body read and dropped, the log, status and stop are the
  HTTP proxy's own, and a rule's edits and faults act on it, edits on a recorded head through `rewrite-head`, as on
  an upstream's. `replay.shen` holds the reading of the transcript and the choice of response, in 288 lines. A
  recorded response that ended its connection ends it again, and bytes that are not HTTP end the connection.
- A rule's own response answers in place of the recording and leaves the recordings as they are, as the upstream
  would not have seen the request. The log's `http_request` events have the plan's `action` and a `source`:
  `recording`, `rule`, `upstream` or `none` for the 404. Taking the rules cost nothing measurable: 3000 requests on
  a kept connection, with no rules, took 37.6 to 38.9 µs each, three runs, against 37.0 to 37.4 for a replay whose
  supervisor answered from the recordings alone, within what runs of either vary by.
- A key's responses go out in the order of their requests, from `req`, not of the lines, which come as exchanges
  end. Left out, and counted by reason in the listening line and the status's `skipped_reasons`, are exchanges
  without a response (`no_response`), the proxy's own responses (`synthetic`), those cut short (`incomplete`, and
  `body_truncated`, a body longer than `--transcript-body` kept, so that a recording of large responses would
  otherwise replay as 404s with only a count to show for it), `101`s (`upgrade`), and with `--match-body` a request
  body the transcript does not hold whole (`request_body`). An error in a line's JSON gives the byte within the
  line: `json` counts from the start of the bytes it reads, which are the file's, so a line that fails is read again
  from a copy of its own.
- With `--upstream`, a request with no recording goes there, under the rules, as an HTTP proxy sends it:
  `replay-answer` leaves the plan without a response, so the worker forwards it, and faults on the request act on
  it. A replay takes `--transcript` too, where the responses it replays are its own, `synthetic`, and the
  upstream's are recorded as they came. A key that has a recording never misses, as its last response is sent again,
  so what the upstream answered never shares a key with what was replayed, and the second transcript can follow the
  first in one file that answers both. A `--transcript` that names the transcript being replayed is refused, as
  opening it would empty it.
- `--match-body` adds the body to the key, as requests that differ only in their body, as RPC over `POST` does, got
  each other's responses in turn: its data in base64, chunks joined, their extensions and trailers left out, so a
  chunked body and a `Content-Length` one with the same data share their recordings. The plan is asked for once the
  request is read, so the worker reads the body first, up to a byte past the longest data recorded, the recordings'
  `match-limit`, and for a chunked body a head's `--max-head` more, as the framing has no bound of its own, and keeps
  what it read: the forwarder sends it after the head, and a synthetic response drains the rest. A longer body, or
  one whose framing takes more, has no key and misses. A client that sent `Expect: 100-continue` gets the replay's
  `100` before that read, and a miss goes to the upstream without that header, so the upstream sends no second one;
  another expectation goes on as it came, for the upstream to refuse with a `417`. Without the flag the worker reads
  nothing ahead. The transcript's side decodes a recorded chunked body after checking it with the forwarder's
  scanner. 3000 `POST`s with 256-byte bodies on a kept connection, replayed from 1000
  recordings with 1 KB responses: 37.2 to 38.7 µs each with `--match-body`, and 37.4 to 38.5 without, in
  alternation.
  - Rejected: a key of the body's bytes as framed, as a chunked body then matched only one sent in the same chunks,
    which follow the writes of whatever client sent it.
- The control port's `rewind`, or `POST /rewind`, starts every key from its first response again, as a suite of
  tests run twice against one replay got each key's last response the second time: the recordings keep each key's
  full list, and a second table, `left`, what is still to come of the keys that have sent one, which `rewind`
  replaces with an empty one. The rules keep their counts and their PRNG; resetting those would be a reset of the
  whole proxy, which a restart does. Other proxies answer `only a replay rewinds`. 3000 replayed `GET`s on a kept
  connection took 38.0 to 40.5 µs each, against 37.1 to 42.9 without the table, in alternation.
- A transcript of 10000 exchanges with 1 KB bodies, 13 MB, loaded in 54 to 65 ms to the listening line, three runs,
  and 3000 requests on a kept connection took 37 µs each.
- Cases record through a scenario and replay with the upstream gone, replay under a scenario's rules and the CLI's
  flags, send misses to an upstream and a second transcript, match bodies however they were chunked, and rewind,
  plainly and over HTTP. Builds with planted bugs fail them: a key's responses newest first, the last response not
  repeated, a recorded close not ending the connection, an incomplete response kept, an error's byte counted from
  the file's start, a rule's own response replaced by the recording, edits left off a recorded response, misses
  answered with a 404 despite the upstream, no refusal of the transcript being replayed, the live key without the
  body, the body read ahead not forwarded, no `100` before the read, keys from framed bytes, no room for chunked
  framing, room without a bound, a request body that is not whole kept, the head sent on with `Expect`, any `Expect`
  left out, a rewind that does nothing, recordings used up in the table that `rewind` keeps, a rewind on a proxy
  that is not a replay, and a response cut short counted as the proxy's own. The suite has 58 cases, and passes
  here and on Windows 10.

## `fault-proxy`'s waits on a throttled macOS (2026-12-09, Apple M3 Max, macOS arm64, against aac2a4fa)

- CI's macOS runner failed the trickle across chunks over HTTP, at 1.40 to 1.54 s where 0.74 was due, while TCP kept
  its rate beside it. HTTP's writer waited for its next interval in `channel.wait-any`, a timed wait on a condition,
  and TCP's loop in `poll`. macOS stretches the first where it throttles a process, as `taskpolicy -b` does here, and
  as CI's runner evidently does: averaged over 20 waits of 50 ms, `pthread_cond_timedwait` took 139.5 ms,
  `pthread_cond_timedwait_relative_np` 137.5 and `nanosleep` 136.7, while `poll` with no descriptors took 50.8, and
  at normal priority 53.8, 54.0, 53.1 and 50.9. A wait 50 ms late begins the trickle's next interval anew, so the
  rate halves. The latency tier, `taskpolicy -l`, changes none of them.
- `wait-unless` in `tcp.shen` waits in `poll` on POSIX, in slices of 50 ms that look at the stop channel, and in
  `channel.wait-any` on Windows, where `WSAPoll` refuses no descriptors and the wait kept its rate. HTTP's writer
  and TCP's loop, where it has no socket to poll, wait there. With only the proxy under `taskpolicy -b`, the
  trickle across chunks took 2.11 to 2.18 s over HTTP before, for 0.74 due, and 0.756 after; TCP 0.754 both times.
- Left alone: `channel.wait-any` itself. Its timeout could keep its time only with a descriptor for each isolate to
  poll, which senders would write to, as a pipe, for a program on a throttled macOS whose isolates wait on channels
  by the clock. Waits that a message ends, as the supervisor's, lose nothing.
- The test itself was slow there too: CI then failed the same case over TCP, at 1.23 s for 0.72 due. Its upstream
  wrote 60 bytes, then slept 10 ms, and Python's `time.sleep` is `nanosleep`, which the runner stretches as it did
  the proxy's waits: 26 such sleeps took 0.283 s here, and 2.399 s under `taskpolicy -b`. The upstream was then
  slower than the trickle, and the proxy passed its bytes at its pace, over both protocols, as in an earlier run, at
  1.22 s over HTTP. Each write is now due 10 ms after the one before, from the first, however long a sleep took. With
  the whole suite under `taskpolicy -b`, the case failed at 2.52 and 2.53 s before, and all 58 cases passed after.

## The HTTP listener's failed accepts (2026-12-06, Apple M3 Max, macOS arm64, against 778e605b)

- `http/listener` had the weakness that a second review of `fault-proxy` found in its acceptor. Both were reproduced
  with a server on the listener and a Python client:
  - 30 peers that connect with `SO_LINGER` {1, 0} and close at once: the first that the supervisor accepted failed
    `socket.set-up` with `socket: setsockopt: Invalid argument`, which left `admit` and stopped the run with that
    error, its listener closed, so the next request was refused;
  - under `ulimit -n 64` with `max-connections` 200, the 62nd connection's accept failed with `EMFILE`, which went
    to `note-error` and stopped the run in the same way.
- A peer whose set-up fails is closed, as `socket.set-up` does, and skipped at once. An accept that fails with
  `ECONNABORTED` or `ECONNRESET`, a peer gone before it was accepted, as Windows and the BSDs report, does the same;
  `socket.peer-gone?` gives that test of an accept's errno, so that other loops over `socket.c-accept` share it.
  `EBADF`, `EFAULT`, `EINVAL` and `ENOTSOCK` mean the descriptor is not a listening socket: these alone still stop
  the server with the error, as nothing in the listener closes or replaces it while it runs. Any other failure, such
  as running out of descriptors or memory, waits 100 ms on the connections' monitors and the events channel, so that
  a connection that ends, freeing its descriptor, ends the wait. `http.stats` counts all of these in a seventh
  field. Nothing is printed: a library has no log.
- On macOS an accept that fails with `EMFILE` has already taken the connection off the queue, and drops it: a client
  waiting in the backlog sees its connection close. Linux keeps it. The test's client connects only once it has
  freed the descriptors, as one waiting in the backlog would never be answered on macOS.
- Measured after the fix: the 30 resets are skipped and the next request is served, with 30 in the new count; out of
  descriptors, 10 failed accepts in the second the client held them, then requests served. A run that skips 60
  resets and serves one request takes 52 ms, most of it the 50 ms turn before the stop is seen.
- Left as it was: `launch` failing to make its stop channel or spawn the connection's isolate still stops the
  server, as with the listener's own failure. Neither was seen to fail here.
- `make test-http` has a case of 60 resets, which fails before the fix and also checks that they take less than
  3 s, as a wait after each would take 6 s, and one in `tests/http_listener_descriptors.shen`, run under
  `ulimit -n 64` except on Windows, which fails before the fix. The suite takes 9.4 s. `tests/socket.shen` checks
  `socket.peer-gone?`'s codes and its typed call.
