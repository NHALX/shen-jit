"""Repeat production fault-proxy teardown and SIGINT/SIGTERM with a live worker."""
import argparse
import os
from pathlib import Path
import signal
import socket
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path("example-apps/fault-proxy").resolve()))
import test as proxy


def connected(binary, upstream, sig):
    # --stdin-stop parks a worker on a pipe. Leave it and the TCP session
    # open until after wait(), including when the control socket ends the app.
    child = proxy.ProxyProcess([binary, "tcp", "127.0.0.1:0", upstream,
                                "--control", "127.0.0.1:0", "--stdin-stop",
                                "--shutdown-grace", "0"], stdin=subprocess.PIPE)
    with socket.create_connection(proxy.parse_host_port(child.ready_info["listen"]), timeout=5) as peer:
        peer.sendall(b"x")
        assert peer.recv(1) == b"x"
        if sig is None:
            child.stop()
        else:
            child.proc.send_signal(sig)
            status = child.proc.wait(timeout=5)
            assert status == -sig, (sig, status, child.proc.stderr.read())


def check(host, rounds):
    with TemporaryDirectory() as folder:
        binary = str(Path(folder) / "fault-proxy")
        subprocess.run([host, "build", "example-apps/fault-proxy/fault-proxy.shenmod",
                        "-o", binary], check=True, timeout=90)
        upstream = proxy.TcpEchoServer()
        try:
            for _ in range(rounds):
                try:
                    proxy.test_replay_upstream(binary)
                    for sig in (None, signal.SIGINT, signal.SIGTERM):
                        connected(binary, upstream.addr_str, sig)
                finally:
                    while proxy.ProxyProcess.started:
                        child = proxy.ProxyProcess.started.pop()
                        child.kill()
                        child._reader.join(timeout=2)
                        for pipe in (child.proc.stdin, child.proc.stdout, child.proc.stderr):
                            if pipe:
                                pipe.close()
        finally:
            upstream.close()
    print(host, rounds, "rounds of replay, connected stop, SIGINT and SIGTERM passed", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--rounds", type=int, default=25)
    parser.add_argument("hosts", nargs="+")
    args = parser.parse_args()
    os.environ.setdefault("SHEN_JIT_MAX_HEAP", "1G")
    if args.rounds < 1:
        parser.error("need at least one round")
    # Background shells may leave SIGINT ignored across exec. A caught
    # Python interrupt becomes the default disposition in the proxy.
    signal.signal(signal.SIGINT, signal.default_int_handler)
    for host in args.hosts:
        check(host, args.rounds)
