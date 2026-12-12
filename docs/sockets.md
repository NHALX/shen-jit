# Sockets

`lib/socket.shen` is TCP and UDP, over IPv4 and IPv6, written over [the FFI](ffi.md) in Shen alone.

```shen
(let S (socket.connect "example.com" 80)
  (do (socket.send S "GET / HTTP/1.0c#13;c#10;c#13;c#10;")
      (output "~A~%" (socket.recv-string S 4096))
      (socket.close S)))
```

```sh
shen-jit eval -m socket -l program.shen
```

## Loopback example

A server and a client, taking turns: on loopback a connection is made before the server accepts it, and a short
message waits in the socket until it is read.

```shen
(let L (socket.listen "127.0.0.1" 0)
     C (socket.connect "127.0.0.1" (socket.port L))
     _ (socket.send C "hello")
     S (socket.accept L)
     _ (socket.send S (socket.recv S 100))
     _ (socket.close S)
     _ (socket.close L)
  (do (output "~A~%" (socket.recv-string C 100))    \\ hello
      (socket.close C)))
```

## Socket operations

| Function | What it does |
| --- | --- |
| `(socket.connect Host Port)` | Tries each address the name has |
| `(socket.listen Host Port)`, `(socket.port S)` | Port 0 means any free one, and `socket.port` says which |
| `(socket.accept Listener)` | Waits for a client, and gives its socket |
| `(socket.peer-gone? Errno)` | Whether a failed accept's error number, which `shen-jit.errno` gives after `socket.c-accept`, means a client that went away before it was accepted, `ECONNABORTED` or `ECONNRESET`, which the next accept does not see again |
| `(socket.send S Data)` | Sends all of a string or byte buffer |
| `(socket.recv S N)` | Waits for data, and gives a buffer of at most N bytes. Over TCP, an empty one means the other end has finished |
| `(socket.recv-into S B)`, `(socket.recv-string S N)` | Fills what it can of a buffer and says how much, and the same as `socket.recv` as a string |
| `(socket.udp-bind Host Port)`, `(socket.udp-connect Host Port)` | A UDP socket at that address, with port 0 for any free one, or one that sends to and receives only from that address |
| `(socket.udp-resolve S Host Port)` | An address of S's family, IPv4 or IPv6, to send to, which `socket.address-host` and `socket.address-port` read |
| `(socket.send-to S Address Data)` | Sends a string or byte buffer as one datagram, which may be empty |
| `(socket.recv-from S N)`, `(socket.recv-from-into S B)`, `(socket.recv-from-string S N)` | Waits for a datagram, and gives `(@p Data Peer)`, with Data as `socket.recv`, `socket.recv-into` and `socket.recv-string` give it. One longer than N or B is cut to fit, and the rest is lost |
| `(socket.readable? S Ms)` | Whether there is something to read, waiting that long at most |
| `(socket.poll-many [[S Events] ...] Ms)` | Waits on several sockets, and gives `[[S Events] ...]` for those ready, in the same order |
| `(socket.receive-buffer S Bytes)` | Lets the system hold that many bytes for S unread, past which UDP drops datagrams, and gives the size it then reports: Linux takes at most `net.core.rmem_max` and reports twice what it takes, and macOS refuses more than `kern.ipc.maxsockbuf` |
| `(socket.unacknowledged S)` | How many bytes sent on S the other end has not acknowledged, those the system has yet to send among them, as before a reset, which drops them: `SIOCOUTQ` on Linux and `SO_NWRITE` on macOS. Windows does not say, and gives `[]` |
| `(socket.shutdown S)`, `(socket.no-delay S)`, `(socket.reset S)`, `(socket.close S)` | Tells the other end nothing more will be sent, sends small writes at once, closes a connection at once with a reset, dropping what is unsent, and closes |

A socket is an integer. Ctrl-C at the REPL ends a wait on one, and a kill reaches an isolate waiting on one. A send
to a closed connection raises instead of ending the process. The comments at the top of the file list every function.
Typed code can call those above but `socket.recv`, `socket.recv-into`, `socket.recv-from` and `socket.recv-from-into`,
whose buffers have no Shen type, and `socket.unacknowledged`, which gives a number or `[]`, and sends strings: over
TCP, bytes go through a socket endpoint.

A datagram may be empty, and is still one. Its peer is an address as `socket.udp-resolve` gives, to answer with
`socket.send-to`; IPv6 writes it as RFC 5952 does, with a zone as a number.

Events for `socket.poll-many` are `(socket.readable-event)`, `(socket.writable-event)` or both, with
`shen-jit.bit-or`, and it may give `(socket.error-event)` and `(socket.hangup-event)` too, and `(socket.invalid-event)`
for a number that is no open socket, except on Windows, which raises when no socket in the list is open.

## Related libraries

[Socket I/O endpoints](io-sockets.md), the module `io/socket`, put a
connection behind the I/O library's readers and writers, with deadlines.

[Networking](networking.md), the `net` modules, is a TCP/IP stack in
typed Shen that allocates nothing once it is set up: TCP, UDP and ICMP over IPv4 and IPv6 on one link, with
multicast, DHCP and DNS, and how its code is written.
[In-memory IPv4 and UDP](net-udp.md) sends datagrams between
two typed Shen peers over bounded packet queues, with a caller-supplied clock.
[In-memory TCP](net-tcp.md) uses the same link for
individual connections and bounded listeners with preallocated TCP sliding windows.
[Linux TUN and TAP packet I/O](net-tun.md) connects the packet queues
to a Linux kernel network interface, and its shared interface serves TCP, UDP and ICMP over IPv4 and IPv6 on
one link.
