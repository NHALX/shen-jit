"""A pending SIGINT reaches the REPL through nested traps and native loops."""
import os
from pathlib import Path
import select
import signal
import subprocess
from tempfile import TemporaryDirectory
import time


def session(guest, args, steps):
    with subprocess.Popen([guest, *args], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.STDOUT, start_new_session=True,
                          env=dict(os.environ, SHEN_JIT_MAX_HEAP="1G")) as p:
        output = bytearray()
        try:
            for send, expect in steps:
                if isinstance(send, int):
                    time.sleep(0.15)
                    for _ in range(send):
                        p.send_signal(signal.SIGINT)
                else:
                    p.stdin.write(send.encode())
                    p.stdin.flush()
                deadline = time.monotonic() + 10
                while expect.encode() not in output:
                    wait = max(0, deadline - time.monotonic())
                    assert select.select([p.stdout], [], [], wait)[0], (args, expect, output)
                    chunk = os.read(p.stdout.fileno(), 4096)
                    assert chunk, (args, expect, output)
                    output.extend(chunk)
            p.stdin.close()
            assert p.wait(timeout=10) == 0, output
        finally:
            if p.poll() is None:
                os.killpg(p.pid, signal.SIGKILL)


def check(guest):
    prompt = ("", "(0-) ")
    session(guest, ["repl"], [
        prompt,
        ("(+ 1\n", ""), (1, "(0-) interrupted"),
        ("(+ 3 4)\n", "(0-) 7"),
        ("(trap-error (read-byte (stinput)) (/. E caught))\n", ""), (1, "(1-) interrupted"),
        ("(+ 5 6)\n", "(2-) 11"),
        ("(define spin N -> (spin (+ N 1)))\n", "(fn spin)"),
        ("(trap-error (spin 0) (/. E caught))\n(+ 1 2)\n", ""), (1, "(4-) interrupted"),
        ("", "(5-) 3"),
        ("(let P (shen-jit.install [code again-test 1 3 [] [[loop 0] [again 0]] []]) (P 0))\n", ""),
        (1, "(6-) interrupted"), ("(+ 8 9)\n", "(7-) 17"),
        # The interrupt handler is the only reader of L after cleanup collects.
        ("(let L (cons 41 []) (shen-jit.trap-interrupt "
         "(shen-jit.finally (freeze (spin 0)) (freeze (shen-jit.collect))) "
         "(/. E (+ (hd L) (shen-jit.interrupt-id E)))))\n", ""),
        (1, "(8-) 42"), ("(+ 21 22)\n", "(9-) 43"),
    ])
    with TemporaryDirectory() as directory:
        path = Path(directory) / "early.shen"
        path.write_text("""(define count-down N -> (if (= N 0) done (count-down (- N 1))))
(count-down 5)
(define branch N -> (if (= N 0) 1 (+ (branch (- N 1)) (branch (- N 1)))))
(branch 2)
(set early.loop (/. X (X X)))
((value early.loop) (/. Y done))
(define ping N -> (if (= N -1) (ping 0) (pong (+ N 1))))
(define pong N -> (if (= N -1) (pong 0) (ping (+ N 1))))
""")
        session(guest, ["eval", "-l", path, "-r"], [
            prompt,
            ("(count-down 100000000000000)\n", ""), (1, "(0-) interrupted"),
            ("((value early.loop) (value early.loop))\n", ""), (1, "(1-) interrupted"),
            ("(trap-error (ping 0) (/. E caught))\n", ""), (1, "(2-) interrupted"),
            ("(branch 55)\n", ""), (1, "(3-) interrupted"),
            ("(+ 1 2)\n", "(4-) 3"),
        ])
    session(guest, ["repl"], [prompt, (300, "interrupted"), ("(+ 8 9)\n", "(0-) 17")])


check("build/shen-jit")
