# Binary layouts, TCP, UDP and packet networking

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

## Binary layouts, grammar ranges and types over fixnums (2026-11-19, Apple M3 Max)

- `lib/layout.shen` and the grammar entry points `<rule>.parse-at` and `<rule>.end-at` come from an experiment that
  declared a networking stack's packet formats as its RFCs draw them, on branch `net-dsl`. There, reading fields
  through layouts measured as reading raw offsets, 37.7 against 37.6 ms for 10,000 UDP echo cycles and 361.6 against
  361.4 for its TCP connections, and a typed caller's code showed the reads inline with no call. **Rejected: writing a
  layout field by field**, which cost 12% and 6% there, a read, mask and store for each field narrower than a byte;
  `write-layout` packs them. `.parse-at` and `.end-at` take a kept state and a range of a view because `.parse` made a
  state per parse and needed a view of the range, two allocations per packet. The frame library's header is the first
  layout here. `make test-layout` checks the generated code against raw bytes, ranges, namespaces and inlining.
- `shen-jit.represent`, from the same experiment, where an opaque type for TCP's sequence numbers, converted to and
  from fixnums by the identity, made `fx<` across the wrap a type error, but left its values in slots: a loop of
  sequence arithmetic took 0.061 to 0.070 s against 0.021 with fixnums. Declared represented by fixnums, the
  annotations of the type read as fixnum's to the lowerer, and the loop takes 0.024 s, in word registers, while the
  typechecker still refuses `fx<` on it. The rewrite runs only once a type has been declared.
- `(skip N)`, from the same experiment, where a length-prefixed field's bytes were a rule calling itself once a byte:
  10,000 parses of a 255-byte field took 8.6 ms that way and 0.13 to 0.17 with the item, in a sealed typed build. Its
  bounds check is the form the streaming variant rewrites, so a read from a reader waits for the bytes.

## Buffer fields and mutation names (2026-11-19, Apple M3 Max)

- Added typed unsigned 16- and 32-bit big-endian reads and stores on buffer views. A store checks
  the whole field before writing. Binary framing uses these accessors for its header.
- Buffer stores follow Shen's `vector->` convention. `copy-into!`, `append!`, and `append-byte!`
  mark operations that modify a destination view or builder. Tests cover typed calls, unaligned
  fields, subview bounds, invalid values and read-only foreign storage.
- **A field's bounds tested in one step** (load near 2, executables alternated against the commit
  before). The 16- and 32-bit accessors found a field's offset through `range`, which took `index` of
  both its arguments: three levels under the accessor, one past what the lowerer inlines into code
  that calls, so each accessor's own code called `check` and `field-offset` and kept nothing in
  registers. `field-offset` now makes the test itself, as `u8` does, with the same message. In the
  TCP stack on the `net-dsl` branch, the two were 21.5% of a lossy run's samples and are gone from
  it; the run took 248.7–249.2 against 243.1–244.1 ms, its UDP echo 25.7–25.8 against 24.5–24.6, and
  the TCP executable is 12 KB smaller.
- **`write-layout` checks its bytes once** (2026-11-19, Apple M3 Max, load near 3, executables alternated against
  the commit before). Each store of a layout written whole went through `buffer.u32-be->`, `u16-be->` or `u8->`,
  each checking the view and the range again, and in a caller that calls, such as TCP's `write-segment` and IPv4's
  `write-header`, each was a call: 16% of the TCP stack's lossy run, with `bswap32` already inline. Now the bytes
  from the first store's to the end of the last's are checked against the view once, with a new
  `buffer.offset-at`, and the stores go to its storage with the primitives, a constant's bytes swapped as the code
  is read. Every value given is checked against its field's width as it is bound, where one stored alone was left
  to its store's check, so that a 16-bit value stored swapped cannot lose bits; nothing is stored before every
  check has passed. On the `net-dsl` branch, TCP's lossy run 170.8–171.2 against 162.0–162.8 ms, its UDP echo
  22.4–22.5 against 21.6–21.7.

## Validate checksum spans once (2026-11-19, Linux x86-64 in Docker Desktop)

- The one's-complement sum shared by IPv4 and IPv6 validates the packet span
  once and then reads 16-bit words from its storage. A UDP regression covers
  unaligned subviews, odd-length spans, seeded sums, and the subview boundary.
- Compared with the build before it, with HTTP's example connections kept alive, in three alternating runs per
  build and device.
  Each run timed 240,000 requests across four keep-alive connections, two per
  address family. The mix was 90% `/health` and 10% 8 KiB `/payload`.
  TUN rose from 29,473 to 40,430 requests/s and p99 fell from 475 to 268 µs.
  TAP rose from 24,560 to 36,334 requests/s and p99 fell from 562 to 297 µs.
- All six optimized benchmark runs measured zero heap words allocated in
  transport after setup, with a five-word positive control. The portable
  networking suites and the Linux TUN and TAP integration suites passed.

## Bounded TCP TIME-WAIT records (2026-11-19, Linux x86-64 in Docker Desktop)

- With the original four-slot HTTP example on TUN and TAP, the fifth
  connection attempt timed out after four successful server-first closes.
  Moving TIME-WAIT into 128 smaller records let each device complete all
  100 requests, alternating IPv4 and IPv6. The full workload delivered 115
  responses with zero Shen heap words allocated in the transport loop and
  a five-word positive control on each device.
- The records added 26,680 bytes of setup allocation and retained Shen
  heap on each device. TUN allocated 375,168 bytes and retained 143,080 bytes.
  TAP allocated 425,616 bytes and retained 193,528 bytes.
- An injected-clock fixture filled a one-record table, kept the next
  connection in its stream slot, and retried release when the record expired.
  It also checked IPv4 and IPv6 duplicate FINs, sequence wraparound, and
  deferred ACKs under transmit backpressure.

## Declared packet formats (2026-11-19, Apple M3 Max, and Linux arm64 in Docker Desktop)

- An experiment, on branch `net-dsl`: the networking code rewritten to say what its RFCs say, after
  VPRI's STEPS, which drew TCP/IP's headers from the RFCs' diagrams. `deflayout` declares a header as
  its rows are drawn and defines typed accessors that inline, `write-layout` writes a whole header in
  packed stores with its constants folded, and `defflags` names a field's bits as constants made when
  the code is read. `lib/net/wire.shen` declares 21 formats. [Networking](../networking.md) describes
  the code as it is written now.
- Offsets written by hand in `lib/net` went from 192 to 11, and numeric flag tests in TCP from 36 to
  0; lines of code from 4,475 to 4,602, 96 of them declarations. TCP's handshake became rules on state
  and segment.
- Medians of 15 interleaved runs, 10,000 UDP echo cycles and the TCP connections: reading by name cost
  nothing measurable (37.7 to 37.6 ms, 361.6 to 361.4 with packed writes). **Rejected: writing a
  header field by field**, 37.6 to 42.0 ms and 361.7 to 385.0, a read, mask and store for each field
  narrower than a byte; `write-layout` replaced it. The converted UDP and TCP measured 36.9 and
  356.2 ms against 37.6 and 363.1 before them, and rules for the handshake 364.7 against 364.1.
  Nothing allocates, and the TUN and TAP suites, against Linux's own TCP, ARP, DHCP and DNS, used no
  heap words.
- Found on the way: a sealed call of no arguments that was not inlined crashed the lowerer, now fixed
  on `main` (see "Calls of no arguments taken for C calls").
- TCP's options became a grammar, `<options>`, by kind as RFC 9293 lists them, parsed with a new
  `<rule>.parse-at` over the options' range and a state the peer keeps, as `.parse` made a state and
  needed a view of the range: two allocations per segment. It cost 1.4% of the TCP connections (351.8
  to 356.9 ms), which parse options on every segment, and passes against Linux's TCP options, timestamps
  included. **Found: a typed grammar rule in a program saved sealed compiled again at every call**
  unless `grammar.finish` had made its loops (1,206 code objects for 1,000 parses, against 9; the TCP
  workload 265 s against 0.36), on `main` too; `grammar.finish` now has a type, so a typed library calls
  it as it loads.
- A guard at the end of an alternative ran after the rest of an option list, so a failing rest was parsed
  again by the next alternative, each level doubling the work: 1,000 parses of ten size options and a
  malformed one took 31.4 ms, 0.25 with `(where Guard)` items first. DHCP's options commit with `require`
  once an option is known. DNS names find their end with a new `<rule>.end-at`.
- TCP's segment became a record read once, `read-segment`, and all of its dispatch rules on state and
  flags taking the peer, the record and the time, where functions took ten and eleven positional
  fixnums: 362.9 to 367.1 and 368.4 to 370.9 ms, with the UDP echo, which runs none of it, moving as
  much. Linux's TUN and TAP suites pass with no heap words.
- **Rejected: an opaque `seq` type for sequence numbers.** Identity conversions to and from fixnums made
  `fx<` across the wrap a type error, but a value of a type the typed compiler does not know stays in a
  slot, its arithmetic generic: a loop of sequence arithmetic took 0.061 to 0.070 s against 0.021 with
  fixnums. It would need a way to say that a type is a fixnum underneath, for registers alone.
- With `shen-jit.represent` on `main`, TCP's sequence numbers became a type, `seq`, in `lib/net/seq.shen`,
  represented by a fixnum. The peer's and the segment's sequence fields are `seq`s; two fields that hold a
  sequence number or -1 stay fixnums, converted where used, since a type with a case for none would allocate.
  The listener's hash had added its words with sequence addition, which the types refused; it uses `add32`.
  The TCP connections took 365.3 to 366.3 ms and 365.0 to 366.1 in two runs, UDP 38.0 to 38.3, and the TUN and
  TAP suites used no heap words. The options' and names' bytes are passed with `main`'s `(skip N)`, so
  `lib/net/wire.shen` declares formats only.
- TCP's options grammar checked a segment's options and found the size, and a walk written by hand read
  them again, three times for a SYN and once for every ACK with SACK on. The grammar now stores what each
  option offers in the segment it passes to the rest of the list, and the walk is gone; neighbor
  discovery's grammar stores the link-layer addresses its walk had found. TCP connections 366.9 to 368.3
  and 367.1 to 366.6 ms, at a load of 4. No test reached the default size a SYN gets when it offers none,
  536 bytes, which only a sized table can show, as an ordinary peer's own is 536 too: the interface suite
  checks it now, and its target counts its eight reports, as a failure in any but the last was hidden.
- TCP's options and SACK blocks are written from layouts with `write-layout`, where they were numbers
  such as 50528256 and 1282 packing kinds, lengths and no-ops: the same bytes, 365.3 to 365.5 ms. TCP reads
  and writes no packet bytes by hand now; DHCP's request options are the last in `lib/net`. A field named
  `size` collided with the layout's length, which `deflayout` now refuses, on `main`.
- **Rejected: a grammar item for effects, to write a list of options as a repetition.** TCP's, DHCP's and
  neighbor discovery's option grammars all pass a record to the rest of the list, `(<options> (update R
  V))`, which costs nothing. A repetition computes no values, so it would need an item that runs an
  expression, and a typed rule still needs a value for each alternative: `(do (update R V)) := true` is as
  long as what it replaces. DHCP's `require` on each option comes from its policy of passing over a known
  option of the wrong length, which makes its catch-all overlap the known ones.
- Brought IPv6's extension headers and reassembly from the other branch as written,
  adapted where they met converted code: the transports' `-at` functions read through layouts, and ICMPv6
  errors give their type and code apart. TCP connections 413.4 to 415.0 ms at a load of 3; the TUN and
  TAP suites reassembled 2,189 bytes from three reordered fragments with no heap words. `test-net-ipv6`
  runs two suites in one process now, and counts both reports.
- Then rewrote the walker: layouts for the extension, routing and fragment headers, the options as a
  grammar of RFC 8200's actions, and a table of next headers written as a function of literal patterns,
  with the walk and the check for whether an error may be sent as rules on its answer. Raw byte reads and
  writes there and in the fragment table and interface went from 20 to 1. Timed alone, 1,000,000 parses,
  medians of 15: a plain IPv6 and UDP packet 10.14 to 9.16 ns, as one with no extension headers now
  returns before any walk; one with hop-by-hop and destination options 69.07 to 108.34 ns. **Found: a
  grammar costs more than a loop written by hand**, about 18 ns for an options header of two options,
  as its rules compile to untyped definitions; compiling them as typed code would help every grammar.
  The walker's `router-alert?`, which nothing called, was left out, for the multicast code to bring back
  through the options grammar.
- Brought the other branch's IGMP and MLD memberships and source-specific subscriptions, adapted where they met
  converted code. The first cost UDP echo 38.1 to 39.1 ms and 38.4 to 39.0, as every IPv4 packet received went
  through the check that accepts options, which only IGMP needs, and every send passed its TTL as a value. Linux's
  TUN and TAP suites passed both, IGMP and MLD group and source changes included, with no heap words.
- Then rewrote them: layouts for IGMP's and MLD's queries, reports, records and both router alerts,
  37 raw byte reads and writes to 0, and MLD's router alert read from what the header walk's grammar
  kept, where it walked the options again. A header without options has its own check again, and a
  unicast send its constant TTL: four runs against the build before multicast, +0.8, +0.2, +0.8 and
  -0.2 ms of UDP echo, TCP within noise. **Found: a case's generality on the frequent path**, IGMP's
  options in every packet's check, cost 2% until the frequent case had its own. Linux's TUN and TAP
  suites pass the rewrite, IGMP and MLD against Linux's own, with no heap words.
- Brought the other branch's TIME-WAIT records, which free a released connection's stream
  slot for the two-minute wait. Its TCP changes did not merge, as they read segments by offsets and walked
  options by hand: written again, a record's segment is read through the options grammar, with a segment
  and state the listener keeps, and answered by rules, its sequences `seq`s and its ACK written with
  `write-layout`. Its one-record fixture passed as written, and inside the TUN and TAP echo tests' allocation
  probe used no heap words. TCP connections 363.8 to 365.2 ms and 420.3 to 422.4, at loads of 3.6 and 4.
- Read the networking code again and changed what read poorly, each step its own commit: the symbol
  families got datatypes admitting only their members, so a misspelt state is a type error (checked in a
  store and a pattern); protocol numbers, ether types, ICMP errors, well-known addresses and the RFCs'
  times got names, the numbers as zero-argument definitions that compile to the constant; the
  interface's IPv6 path carries the packet as a record, definitions of eight arguments or more in
  `lib/net` 30 to 22; TCP's tables and multicast's groups keep IPv4 addresses mapped into IPv6 ones, so
  one find-peer, new-segment, reject-segment and next-sequence serve both families (TCP 2,042 to 1,986
  lines); and tcp.shen split into four files of one namespace. Each against the one before: UDP echo
  and TCP connections within 0.3 ms throughout. lib/net grew from 6,433 to 6,608 lines, mostly
  datatypes and names. Linux's TUN and TAP suites pass with no heap words.
- Brought the other branch's checksum change, "Validate checksum spans once": the sum checks
  its span once and reads the view's storage directly. On this branch's workloads UDP echo went from 38.8
  to 27.8 ms and TCP connections from 370.3 to 277.0: a checked read per word had been a quarter of each.
  Then summed in the machine's byte order, 32 bits at a time, and swapped once (RFC 1071 2(B)): TCP 274.2 to
  265.0 ms, UDP 27.0 to 26.2, with the same checksums.
- **Not adopted from the other branch:** shared packet storage across Ethernet and IP queues,
  about 300 lines for under 1% in its own HTTP benchmark (TUN 40,102 to 40,384 requests/s),
  which is the kind of machinery for little gain this project declines; and a cache of Ethernet egress
  routes, which it reverted itself when native runs showed no gain.
- TCP's presence maps, a bit for each byte of its windows received, sacked and repaired, were walked a bit
  at a time: the SACK scans and their `buffer.u8` were about a third of the lossy run's samples. A module of
  their own now, `lib/net/marks.shen`, walks a ring's map a run at a time, 32 positions to a read in the
  machine's order, with `ctz`, `clz` and `popcount` at a run's end, after checking the map once; it marks
  and clears runs the same way. Every SACK loop is a few runs now: the pipe is runs of sacked and unsacked
  bytes and a count of repairs, a hole's end the nearer of two runs, and a received segment is copied and
  marked a run of missing bytes at a time. The maps have three bytes more, so that a word read at any
  position's byte stays in them. Its test drives three rings, of 203, 64 and 9 positions, by random runs
  across their ends, against a byte for each position, and fails at its first step when the backward
  run is off by one. The lossy run (mode 1) took 244.1–246.5 against 186.9–188.8 ms, UDP echo 24.5–25.3
  against 24.5–25.5, at a load near 2; the scans are gone from the profile, and the calls to C for
  `ctz`, `clz` and `popcount`, which the JIT does not inline, are part of the 16% `sj_primitive` now is.
  Linux's TUN and TAP suites pass with no heap words.

## Scan one network option at a time (2026-11-20, Apple M3 Max)

IPv6 and TCP consume one option per repetition, then handle the end or the option that stops the
scan. Their earlier rules called themselves and could retry an alternative after a later no-match.
TCP shares the kind and length across its payload alternatives. Its first two alternatives still
handle an empty option list and an immediate end marker before entering the repetition.

Five interleaved runs on the networking branch, load 2.25 to 2.39, against the original grammars
with the same compiler. The table gives median ns in the IPv6 header walker or TCP's `read-segment`.

| Input | Before | After |
| --- | ---: | ---: |
| IPv6 Router Alert and PadN | 66.9 | 56.1 |
| IPv6 header with 19 short options | 266.9 | 134.3 |
| TCP SYN with MSS, SACK-permitted and window scale | 92.7 | 86.3 |
| TCP SACK | 75.9 | 70.7 |
| TCP timestamp option | 72.3 | 64.7 |
| TCP without options | 40.9 | 40.4 |
| TCP end marker with 39 bytes of padding | 64.6 | 64.6 |

Entering the repetition before testing the TCP end made empty and padded lists 4 to 6 ns slower.
Using the end rule in both places was tested too. Testing the two end alternatives directly at
entry was faster on this compiler. Both parsers gave the same outcomes, retained fields and error
offsets for 8,678 generated cases, including sliced views and truncated options.

## The networking code's last numbers named (2026-11-20, Apple M3 Max, against 60e58e1)

A review of the networking code after it had been rewritten found what still read as numbers.

- **TCP's state diagram as functions.** Where a connection goes when this end closes, when a FIN
  arrives and when what this end sent last is acknowledged were `cases` chains in three places; they
  are `on-close`, `on-fin` and `on-acknowledged`, each a function from state to state as RFC 9293
  3.3.2 draws them, and `enter` does what entering TIME-WAIT or CLOSED takes. `can-send?` names the
  test of ESTABLISHED or CLOSE-WAIT made four times, the dispatch of a segment by state is rules, and
  the flag words 16, 24, 20 and 2, the retry limit, the first retransmission timeout and the SYN's
  option sizes have names. ICMP's and ICMPv6's messages, neighbor discovery's, and IGMP's and MLD's
  on receipt are each a table from type to a typed symbol, with rules on the answer, as IPv6's next
  headers were; IGMPv3's and MLDv2's record kinds are symbols, with a table to their numbers, where
  1, 5 and 6 went through four functions; and IP's protocol numbers are named where five checks and
  writes still had them. TCP's lossy run 159.3 against 159.1 ms, its lossless run 10.9 and 10.9, UDP
  echo 22.5 and 22.5, nine rounds alternated at load 2.6; the suites pass, and Linux's TUN and TAP
  suites with no heap words.
- **The last bytes by hand.** DHCP wrote its request's options as packed numbers, 13569, 923140355,
  104020539, 12804 and 13828; two layouts, the request's message type and parameter list and an address
  option, write them now, with RFC 2132's codes as their values, and the DISCOVER and REQUEST a client
  sends are the same 328 bytes. DNS reads a compression pointer through a layout, and Ethernet IPv4's
  and IPv6's destinations and their version through theirs, where they read offsets 16 and 24 and a
  shifted byte. DHCP's magic cookie, ports, message types and size, and DNS's record types, class, codes
  and port are named. TCP's lossy run 157.0 against 157.4 ms, lossless 10.9 and 10.7, UDP echo 21.8 and
  21.9, nine rounds at load 3.1; Linux's TAP suites, DHCP and DNS among them, pass with no heap words.
- **One copy of each helper.** The earlier of two deadlines was defined five times, the smaller and the
  larger of two fixnums three times, a test that a MAC address names one station four times, and a
  search of a list of ports twice. `net-link` has `earlier`, `smaller` and `larger`, `net-wire` has
  `mac` and `station-mac?`, and the ports are `element?`; `net-marks` and `net-fragments6`, which do
  not require the link, keep theirs. A namespace's `use` only keeps a prefix from being qualified again,
  so the calls are written `net-link.earlier`. TCP's lossy run 155.8 against 156.7 ms, lossless 10.6 and
  10.7, UDP echo 21.5 and 21.5, nine rounds at load 1.4; a poll and deadline query with 256 connections
  open 7,736 against 7,852 ns, ranges overlapping.

## Limited ICMPv4 errors, and a page on the networking code (2026-11-20)

- A review found that the interface sent an ICMPv4 port or protocol unreachable for every datagram to a
  closed port, where ICMPv6's errors were limited, so a flood of datagrams drew as many replies. Both
  families now keep a budget of the same shape, 8 at once and then one each 100 ms (RFC 1812 4.3.2.8, RFC
  4443 2.4 (f)), a record of two fixnums each; a test sends ten datagrams at once, then two before and two
  after 100 ms, and gets 8, none and one replies.
- `tcp.make-listener` and `net-interface.make` give initial sequence numbers that step by 65,537 from the
  one given, which a peer can predict; `make-host` and `make-table` hash each tuple with two secret keys, as
  RFC 6528 asks. With no source of random numbers in the stack, the unkeyed constructors stay as they are,
  for tests and links one trusts, and their pages say so, and what the keys are for.
- `udp.valid-datagram6?`, `udp.inbox-ingress6` and `tcp.headers6` were called nowhere and are gone; the raw
  calls into the TUN adapter are no longer exported, so `(use net-tun)` gives only its checked API.
- [Networking](../networking.md), a guide page, documents the modules and how their code is written.

## The TCP listener's hash over plain bytes (2026-11-24, Apple M3 Max, against main)

The 16 bytes of HalfSipHash's state, from which initial sequence numbers and first ephemeral ports come,
were a view, so each of a round's eight reads and writes tested the view and then the storage. They are
bytes now, which nothing else reads, in the machine's order, by the raw operations, which test their own
bounds. Over 24 tuples and keys the hash is what it was. An active open from a table, in a typed program,
five rounds alternated: 1.07 to 1.19 µs against 2.41 to 2.52. A connection alone and one with 128 KB, which
hash nothing, take what they did.

- Rejected: `shen-jit.rotate32` for its rotations, 1.98 to 2.06 µs: the JIT has no inline form of it, and
  has of the shifts and masks.

## Vacant TCP slots passed over (2026-11-20, Apple M3 Max, against the branch before it)

A review measured an idle `net-interface.poll` and `next-deadline` at 63 ns with 4 TCP slots and 1.6 µs
with 256, none of them open: both walked every slot, about 6 ns each. The listener now keeps a map of
its occupied slots, a bit each in the `net/marks` form, and one of its TIME-WAIT records in use, set
where a lease is taken and cleared where it is given back, with a count of each. Every scan of slots
and records, the per-poll output and deadline, IPv6's address expiry, matching a segment to its
connection, port claims and accept, tests the slot it reaches and, at a vacant one, the next, then
reads the map from there a run at a time; none reads anything while nothing is open. `net-marks`
checks a map's view once a call, by `buffer.offset-at`, rather than three times, and sizes it by a
shift rather than a quotient.

Seven rounds alternated, load 2.6 to 2.8, ns per poll and deadline query on an interface whose
connections are established and idle. "Spread" opened twice as many and closed every other one.

| Slots, connections | Before | After |
| --- | ---: | ---: |
| 4, none | 61.8 | 51.3 |
| 32, none | 246.0 | 51.9 |
| 256, none | 1606.4 | 51.9 |
| 4, 4 | 164.7 | 168.4 |
| 32, 4 | 371.6 | 237.4 |
| 256, 4 | 1761.1 | 294.5 |
| 256, 4 spread | 1760.6 | 351.6 |
| 256, 64 | 3157.9 | 1902.9 |
| 256, 64 spread | 3053.3 | 2774.6 |
| 256, 256 | 7610.2 | 7722.7 |

(4, 4 is from nine later rounds at load 2.3, with the record scan left out while no record is used.)
TCP's lossy run took 161.2 against 163.9 ms, its lossless run 11.2 against 11.2.

- **Rejected: reading the map at every step.** Finding each next occupied slot from the map alone took
  93 ns with 4 vacant slots, against 60, and 9.6 against 7.5 µs with 256 open: each read of the map
  costs about 11 ns. Register code shifts only by constants and has no `ctz`, `clz` or `popcount`, so
  `net-marks` boxes its words around each of them and calls the primitive. A test of the slot first,
  and of the next one at a vacancy, leaves the map to runs of two or more.
- **Inlining.** A helper of 17 nodes testing the bound and the slot was not compiled in place: a body's
  size counts the end of each list, against a limit of 15. Written as two of at most 15, they are.
  Reading the slot again in the scan's body, after the test had read it, cost 3 ns a slot a scan with
  all 256 open; each scan reads it once.
- **Left:** each open connection still costs about 30 ns a poll and deadline query, in
  `output-ready?`, `drive-output` and `peer-deadline`, idle or not. Hundreds open would want a list of
  the slots with work and a structure of deadlines; nothing here asks for that yet.

The portable networking suites pass, 9,000 connections adding no collections under allocation stress,
and Linux's TUN and TAP suites pass with no heap words.

## One setup record, and one fragment rule (2026-11-21, Apple M3 Max, and Linux arm64 in Docker Desktop)

- **One fragment rule for both families.** IPv4's and IPv6's reassemblies each wrote out when a fragment
  conflicts with what is stored: it ends past the datagram's end, or at it with more to follow; it is a
  second last fragment; it is the last but stored bytes reach past it; or it overlaps them. IPv4 tested the
  third with `>` and IPv6 with `>=`, but both refuse an empty fragment first, and a nonempty one that ends
  where stored bytes reach overlaps them, so the two agreed. `net-fragments.conflict?` is the rule, and both
  call it. The interface's and IPv6's suites pass.
- **A host's setup is one record.** `make-host`, `make-host-sized` and `make-host-limits` took 8, 9 and 10
  positional arguments, six of them fixnums in two runs of three, the TCP slots and the two keys, and the
  UDP slots, the buffer bytes and the TIME-WAIT records, where a swap passes the type checker. `make-host`
  takes the device, the address and a `net-interface.setup` of eight named fields, each of which the
  struct's reader requires once, and `tcp.make-table` takes the bytes, 0 for eight segments, and the
  records, in place of three constructors. The library has 9 lines of code fewer, and a call grows from one
  line to three. The portable suites pass, and Linux's TUN and TAP suites with no heap words.
- **Kept: neighbor discovery reads a router advertisement's options twice.** Its grammar checks every
  option's length and takes the first link-layer addresses, and a second pass applies the prefixes. RFC
  4861 6.1.2 discards an advertisement with an option of length 0 anywhere in it, so applying each prefix
  as the grammar met it would act on a message found invalid later. Advertisements come minutes apart.
- **Not tried: deadlines that cost nothing while idle.** Each poll visits every open connection twice, for
  its output and its deadline, at about 30 ns a connection: 7.7 µs with 256 open and idle. A timer wheel or
  a heap of deadlines would make a poll cost what is due, but must be kept current wherever a connection's
  timer moves, which is in most of TCP's paths.

## Source-specific multicast (2026-11-19, macOS arm64 and Linux x86-64 in Docker Desktop)

- Extended the group table with preallocated INCLUDE filters. Sources stop
  receiving UDP immediately on leave. Their slots retain the addresses through
  two BLOCK reports, then return to the free pool. Portable tests with two
  sources per group cover exhaustion, reuse, intersecting and combining queries,
  and keeping IGMPv3 reports under an older querier.
- Linux TUN and TAP each verified IGMPv3 and MLDv2 ALLOW and BLOCK records,
  including both records in one report during replacement, and the subscribed
  subset of a two-source query. On both devices, two selected datagrams per
  family reached the application across the replacement, with zero Shen heap
  words allocated after setup and a five-word positive control.

## IPv4 and IPv6 multicast (2026-11-19, macOS arm64 and Linux x86-64 in Docker Desktop)

- Added a shared, setup-sized multicast table and any-source UDP delivery. Both
  families send state changes and answer general and group-specific queries.
  Portable fixtures cover capacity, retries under backpressure, and IGMPv1,
  IGMPv2, and MLDv1 compatibility.
- Linux TUN and TAP each observed two join and two leave reports per family,
  general and group-specific query responses, bidirectional multicast UDP, and
  filtering after leave. The probe measured zero Shen heap words after setup
  with a five-word positive control on each device.
- Made TUN HTTP fault injection inspect the queue before each poll and pump.
  The fixture passed its full-suite run and three immediate repeats with zero
  Shen heap words.

## IPv6 extension headers and reassembly (2026-11-19, macOS arm64 and Linux x86-64 in Docker Desktop)

- Added a bounded receive-side header walker and a fragment table sized during
  setup. TCP, UDP, ICMPv6 and Neighbor Discovery use the transport offset.
  UDP inboxes can hold reassembled datagrams larger than the wire MTU.
- Portable fixtures cover option actions and pointers, both chain limits, atomic
  fragment isolation, overlap discard, one-slot exhaustion, expiry with an ICMPv6
  quote, and Neighbor Discovery's fragment rejection.
- Over both Linux device types, TCP with Destination Options and ICMPv6 with
  extension headers completed, and a 2,189-byte UDP payload was delivered intact
  from three reordered fragments. Both workloads rejected an overlap and
  measured zero Shen heap words after setup, with a five-word positive control.

## Dual-stack networking and SLAAC (2026-11-19, macOS arm64 and Linux x86-64 in Docker Desktop)

- Shared the TCP table and UDP bindings across IPv4 and IPv6. IPv6 adds mandatory
  UDP checksums, ICMPv6 echo and port errors, and validated TCP Packet Too Big
  feedback. Packet buffers and addresses are allocated at setup.
- Added bounded NDP, link-local and global duplicate address detection, router
  solicitation, a SLAAC /64 and lifetime tracking. The portable suite exercises
  a conflicting advertisement, an invalid router hop limit, IPv6 path MTU
  reduction to 1,280 bytes, deprecation and expiry.
- TUN and TAP each echoed 39,019 TCP bytes and four UDP datagrams, answered ping
  for both families, and opened an outbound IPv6 stream. TAP additionally resolved
  neighbors in both directions and sent an off-link IPv6 datagram through its
  advertised router. The direct probe read zero Shen heap words after setup on
  both devices, with a five-word positive control. IPv4's 128 KiB benchmark
  stayed at 63, 630 and 3,150 ms at simulated RTTs of 2, 20 and 100 ms.

## IPv4 kernel test coverage (2026-11-19, Linux x86-64 in Docker Desktop)

- Added the portable DHCP and DNS suite to the release matrix and a Linux TUN
  and TAP job in a private network namespace. Both kernel workloads and the
  portable networking targets passed from generated release inputs.
- Kept the existing TUN opener's native signature when adding the TAP opener.
  Derived the ephemeral port start from the tuple hash output so it exposes no
  bits of the sequence secret directly. The 128 KiB windows in the TAP test reserve 311,296 bytes per TCP slot,
  including bitmaps, before metadata.

## DHCP, DNS, and outbound streams (2026-11-19, macOS arm64 and Linux x86-64 in Docker Desktop)

- Added a DHCP client with allocation-free acquisition, renewal, rebind and expiry,
  a bounded DNS A resolver that follows compressed CNAMEs, and a TCP stream handle
  that reads and writes buffer ranges through partial transfers.
- TAP acquired a lease and resolved a compressed DNS result through its configured
  gateway, made an outbound HTTP request, and renewed the lease. On TUN the HTTP
  fixture dropped the request's first data segment and reordered the response. Each
  measured phase used zero Shen heap words, with a five-word positive control.
- Portable tests check DHCP rebind and expiry, transaction validation, and malformed
  DNS compression. The prior 128 KiB throughput benchmark held at 63, 630 and 3,150 ms
  with simulated RTTs of 2, 20 and 100 ms.

## Ethernet and Linux TAP (2026-11-19, Linux x86-64 in Docker Desktop)

- Reused the Linux descriptor adapter for TAP and added typed Ethernet and ARP.
  Each neighbor has a preallocated pending packet queue, with bounded retries and
  expiry. The Ethernet layer chooses the next hop with the IPv4 route table.
- Each Linux device carried 131,124 TCP bytes on eight connections, three UDP
  echoes with one overflow drop, and ping during overflow. The direct Shen heap
  probe read zero words for each device and five words for its positive control.

## IPv4 wire interoperability (2026-11-19, macOS arm64)

- Added bounded fragment reassembly, ICMP unreachable replies, TCP closed-port resets
  and an application abort operation. ICMP fragmentation-needed messages reduce a
  matching TCP flow's segment size after validating the quoted sequence.
- Configurable TCP windows negotiate scaling. A 100,000-byte transfer filled a receive
  buffer without application reads. The path MTU fixture reduced a 1,500-byte packet
  to 600 bytes and observed the repair before the timeout. Fragment fixtures cover
  reordering and overlap rejection. UDP, TCP and interface suites passed.

## Shared IPv4 endpoint table (2026-11-19, macOS arm64)

- Multiple listener ports and outbound connects share the same bounded TCP slots. Bindings
  are configured at setup and UDP ports keep independent receive queues. A caller-supplied
  secret keys the TCP sequence offset, and deadlines expose queued packets and TCP timers.
- The interface fixtures exercised two simultaneous active opens, accept by port, endpoint
  exhaustion, UDP overflow isolation, and a 5 ms simulated link. The existing 9,000 TCP
  and 10,000 UDP cycle workloads added zero collections under allocation stress.

## Pipelined TCP SACK repair (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- A preallocated repair bitmap tracks retransmitted bytes during SACK recovery. The
  sender estimates the original and retransmitted bytes still in flight and paces
  additional repairs against the reduced congestion window.
- The wire test held the first repair and captured the second before either was
  acknowledged. Delivering the second first merged two SACK blocks without advancing
  the cumulative ACK. A five-loss test sent four repairs and waited for an ACK before
  sending the fifth.
- The Linux heap probe measured zero Shen heap words through 16 runs of both cases and
  the mixed TUN workload. The allocating control used five words. The 9,000-connection
  stress run added zero collections.

## TCP selective acknowledgments (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- SYN and SYN-ACK negotiate SACK-Permitted. The receiver reports up to four ranges from
  the receive bitmap, most recent first. A transmit bitmap keeps advisory SACK state
  through cumulative ACKs and is cleared on timeout.
- The wire test dropped 36- and 12-byte segments in one flight near sequence wrap. Both
  gaps were recovered at 25 ms of simulated time, before the one-second timeout. The
  second retry stopped at the next selectively acknowledged byte. The test also covered
  a legacy SYN and ignored a SACK range beyond the outstanding flight.
- The Linux heap probe included 16 runs of the two-loss test and the mixed TUN workload.
  It measured zero Shen heap words after setup, with five words for the allocating
  control. The 8,000-connection stress run added zero collections.

## TCP congestion control (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- The congestion window bounds new data and timeout replay. It starts at four MSS and
  grows by up to one MSS per advancing ACK during slow start. Congestion avoidance counts
  acknowledged bytes and grows by one MSS per window. Loss sets the threshold from the
  outstanding flight. Timeout restarts at one MSS, and fast retransmit caps the window at
  the threshold while the affected flight is acknowledged.
- Wire tests grew the flight from four to five and then six segments. Timeout reduced a
  six-segment flight to one retransmission, then ACKs permitted two and three segments.
  Three separate ACKs at that threshold allowed one additional segment in total.
  Fast retransmit halved a four-segment outstanding flight.
- Starting at four MSS added one RTT to the 128 KiB lossless benchmark. The transfer took
  63, 630 and 3,150 ms at 2, 20 and 100 ms RTT, up from 61, 610 and 3,050 ms.
- The direct Linux probe recorded zero Shen heap words through 16 congestion-control runs,
  the other simulated recovery cases, and the mixed TUN workload. The allocating control
  used five words. The 7,000-connection stress run added zero collections.

## Adaptive TCP retransmission timeout (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- TCP tracks a single pending RTT sample per connection. The smoothed RTT and its variation
  are fixed-point values in eighths of a millisecond. Retransmission cancels the pending sample,
  and a fresh sample can replace the backed-off timer. The timer retains the one-second minimum
  and 60-second cap.
- A 400 ms handshake and a 900 ms data RTT led to a 1,563 ms timeout. Loss doubled it to 3,126
  and then 6,252 ms. Ambiguous ACKs left that backoff in place. Fresh 100 ms samples brought the
  timeout down to 1,442 ms and eventually to 1,000 ms. A separate test checked the three-second
  data timeout after a retried SYN.
- The Linux heap probe included 16 runs of the adaptive RTT and loss test alongside the other
  simulated recovery cases and the mixed TUN workload. It measured zero Shen heap words after
  setup. The allocating control used five words. The 6,000-connection stress run added zero
  collections.

## TCP fast retransmit (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- Three duplicate pure ACKs with the same advertised window schedule one retry at the
  oldest unacknowledged byte. The receiver retains up to three gap ACKs across polls,
  and the sender keeps the original timeout armed after sending the retry.
- A simulated middle-segment loss recovered at 25 ms with a retransmission timeout of
  1,000 ms. The test held the transmit ring full at the third ACK, verified that window
  updates did not count, and recovered a second gap on the same connection when the fast
  retry itself was lost.
- The direct probe recorded zero Shen heap words across 16 runs of the fast-retransmit
  test and the other simulated recovery cases, followed by the shared Linux TUN workload.
  The allocating control used five words. The 5,000-connection stress run added zero collections.

## Bounded out-of-order TCP receive (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- A preallocated bitmap marks out-of-order bytes in the existing receive ring, one bit per byte.
  The ACK holds at the missing byte and the receive window preserves its right edge. Filling a gap
  makes the contiguous suffix readable and advances the cumulative ACK over it. An early FIN
  takes effect once the preceding bytes are contiguous.
- In-memory tests reordered across sequence and ring wrap, clipped to the window edge, and
  checked overlapping retransmissions and listener reuse after a reset. In the middle-segment
  loss test the cumulative ACK canceled retransmission of the retained suffix.
- The direct probe measured zero Shen heap words across 16 reordered connections, 16 middle-segment
  losses, and 131,124 TCP bytes on eight Linux connections through the shared TUN interface.
  The allocating control used five words. The 4,000-connection stress run added zero collections.

## Bounded TCP sliding window (2026-11-19, Apple M3 Max and Linux in Docker Desktop)

- Each peer now reserves eight MSS worth of bytes in each circular buffer. Cumulative ACKs
  release the acknowledged prefix. A timeout replays the unacknowledged flight, and the
  receiver trims duplicate prefixes. Tests drop a middle segment with later segments
  already in flight, lose an ACK, and exercise byte-ring wrap and 32-bit sequence wrap.
- With the same typed benchmark and 128 KiB payload, the lossless simulated link improved
  from 489 to 61 ms at 2 ms RTT, 4,890 to 610 ms at 20 ms, and 24,450 to 3,050 ms at 100 ms.
  The baseline kept one segment in flight. Two runs of each version produced the same result.
- The Linux probe reported zero Shen heap words after setup across 16 simulated middle-segment
  losses and 131,124 TCP bytes over eight Linux connections on the shared TUN interface.
  A fresh buffer view used five words in the positive control. The 3,000-connection typed
  stress run also added zero collections over its warmup-only baseline.

## Shared IPv4 interface (2026-11-19, Linux in Docker Desktop)

- One typed interface dispatches IPv4 to a TCP listener, a UDP port, and an ICMP echo responder.
  UDP egress still uses the link's transmit queue. Valid UDP packets go into a preallocated
  receive queue and overflow drops the new datagram without holding the link's ingress slot.
- The TUN test filled a two-slot UDP queue and checked Linux ping while all four TCP streams
  were open. The complete first wave echoed and closed before UDP was drained. The two retained
  datagrams and a new datagram echoed, and the second TCP wave reused the listener slots.
  The eight streams echoed 131,124 bytes in total. The heap probe measured zero Shen heap words
  for the full workload and five words for the positive control.
- **A header checked once** (2026-12-05, Apple M3 Max, against main 40bd5366 with its `lib/`). The interface
  checks an IPv4 header, its checksum included, and that its source is unicast, reassembles a fragment, and
  dispatches by protocol; UDP's `accept?` and TCP's `table-ingress` checked all of it again. They now say what
  they check past the header, `udp.valid-udp?` and `tcp.valid-tcp-segment?`, and the interface calls
  `udp.inbox-ingress-checked` and `tcp.table-ingress-checked`, which check only that; `inbox-ingress` and
  `table-ingress` check everything, as before, for a caller with a packet of its own. A broadcast and a
  multicast datagram are checked whole still. 200,000 packets through `net-interface.ingress`, best of seven,
  three rounds alternated: a UDP datagram of 66 bytes, delivered and discarded, 383 to 391 → 262 to 265 ns,
  and a TCP reset that finds no connection 358 to 360 → 271 to 272. A bad UDP or header checksum, a broadcast
  source and a wrong UDP length are dropped as before.

## Bounded TCP listeners (2026-11-19, Linux 7.0.14 in Docker Desktop)

- The listener preallocates connection state and two stream buffers per slot. It routes incoming
  segments by endpoint, rotates output after a successful send, and reclaims expired half-open
  handshakes. Accepted connections keep a generation-specific fixnum token until release.
- The Linux TUN test echoed 131,124 bytes on eight kernel TCP connections in two waves of four. A
  fifth connection attempt timed out while all slots were occupied. The direct Shen heap measurement
  recorded zero words across both waves, including slot reuse, and five words for the positive control.

## Linux TUN interoperation (2026-11-19, Linux 7.0.14 in Docker Desktop)

- Added a Linux TUN adapter over the bounded packet rings. It keeps one ingress scratch buffer and
  writes from the queued packet in place. TCP validates incoming option lengths and honors MSS on SYN.
- A Linux kernel TCP socket sent 16,387 binary bytes through TUN, half-closed, and received the exact
  echo and EOF. The Shen heap probe measured zero words from before the handshake through shutdown.
  The positive control detected five words for one new buffer view. The test ran in an isolated network
  namespace. The in-memory TCP and UDP suites also passed on Linux and macOS.

## Single TCP connection over the in-memory link (2026-11-19, Apple M3 Max, macOS arm64)

- Moved the bounded link and IPv4 header and checksum code into shared typed modules, with the UDP
  API using the same rings. The TCP peers reserve their send and receive buffers at setup and retain
  one segment for retransmission. Fixed clocks let the test drop data, standalone acknowledgments,
  and the final acknowledgment, then exercise retry and shutdown deterministically.
- The VM heap probe measured zero words in 2,000 TCP connections starting immediately after setup
  and in a separate warmed run. Those connections opened, retransmitted, echoed, and shut down.
  The positive control used 80 words for 16 freshly allocated views. Under allocation stress both
  the warmup-only and full runs counted 42 collections, and the control counted 58. The shared-link
  UDP check still counted 29 collections for both its baseline and 10,000-cycle run.

## In-memory IPv4 and UDP (2026-11-19, Apple M3 Max, macOS arm64)

- Added a typed UDP peer and a two-direction in-memory link. Fixed packet arenas and ring metadata
  are allocated at setup. The injected clock sets packet delivery times, and an echo request stays
  queued while its reply has nowhere to go.
- A VM heap probe measured zero words allocated across 10,000 warmed echo cycles, including empty
  polls and full queues. A separate run starting immediately after setup also measured zero words.
  Allocating one buffer view per cycle as a positive control used 80 words across 16 cycles. The portable `test-net-udp` check measures 29 collections with warmup alone,
  29 after the same warmup and all echo cycles, and 45 with the positive control under allocation stress.
  Independent wire fixtures check both directions and the zero-checksum cases.
