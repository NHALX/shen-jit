"""Compare the installed launcher to Shen/JIT via pipes and a terminal."""
import os
import pty
import re
import select
import subprocess
import tempfile
import time
from pathlib import Path


def run(command, *args, source=''):
    result = subprocess.run([*command, *args], input=source.encode(),
                            capture_output=True, timeout=30)
    assert not result.stderr, result
    text = re.sub(rb'run time: [\d.e+-]+ secs', b'run time: TIME secs', result.stdout)
    return result.returncode, text


def terminal(command):
    master, slave = pty.openpty()
    with subprocess.Popen([*command, 'repl'], stdin=slave, stdout=slave,
                          stderr=slave) as child:
        os.close(slave)
        output = bytearray()
        try:
            end = time.monotonic() + 15
            for prompt, reply in [(b'(0-) ', b'(+ 20\n22)\n'), (b'(1-) ', b'\x04')]:
                while not output.endswith(prompt):
                    assert select.select([master], [], [], max(0, end - time.monotonic()))[0], output
                    output.extend(os.read(master, 4096))
                os.write(master, reply)
            assert child.wait(timeout=5) == 0
            assert b'42' in output
            return output
        finally:
            os.close(master)
            if child.poll() is None:
                child.kill()


def test(binary):
    reference = ['build/legacy/c-shen-jit']
    guest = [binary]

    def compare(*args, source='', status=0):
        expected = run(reference, *args, source=source)
        assert expected[0] == status, expected
        actual = run(guest, *args, source=source)
        assert actual == expected, (actual, expected)

    compare('--version')
    compare('eval', '-e', '(shen-jit.trace-text "a")')
    compare('eval', '-e', '(set x 7)', '-e', '(+ (value x) 2)')
    compare('repl', source='(+ 20\n22)\n(tc +)\n(+ 3 4)\n(tc -)\n')
    # Failed annotations search the saved user datatypes. Retry after
    # another prompt to exercise the same closure after collection.
    compare('repl', source='(tc +)\n1 : number\n1 : string\n42\n1 : string\n(tc -)\n')
    compare('repl', source='(simple-error "oops")\n(get-time bogus)\n42\n')
    compare('repl', source='(define frames X -> (if (= X 0) (shen-jit.backtrace) (frames (- X 1))))\n'
                           '(frames 4)\n(shen-jit.sqrt 2)\n(shen-jit.exit 7)\n', status=7)
    with tempfile.TemporaryDirectory() as root:
        path = Path(root) / 'example.shen'
        compare('repl', source=f'(load "{path}")\n42\n')
        path.write_text('(output "forty-two~%")\n')
        compare('script', str(path))
        path.write_text('(define twice X -> (+ X X))\n')
        compare('repl', source=f'(load "{path}")\n(twice 21)\n')
    # Keep a user function across repeated dynamic installations and an error.
    compare('repl', source='(+ 1 2)\n' * 100 + '(define plus1 X -> (+ X 1))\n' + '(+ 1 2)\n' * 300 +
            '(simple-error "caught")\n(plus1 41)\n')
    assert terminal(guest) == terminal(reference)
    print(binary, 'stock launcher, terminal, multiline, types, errors, load, frames and exit matched')


def settings(guest, host):
    stress = "SHEN_JIT_GC_STRESS"
    limit = "SHEN_JIT_MAX_HEAP"
    semispace = "SHEN_JIT_SEMISPACE"
    baseline = dict(os.environ, SHEN_JIT_MAX_HEAP="1G", SHEN_JIT_SEMISPACE="", SHEN_JIT_GC_STRESS="")

    def run(exe, key, value, *exprs):
        args = [exe, "eval", *(word for expr in exprs for word in ("-e", expr))]
        p = subprocess.run(args, env={**baseline, key: value}, capture_output=True, timeout=15)
        return p.returncode, p.stdout, p.stderr

    count = 0
    for key in (stress, limit, semispace):
        for v in ("", "0", "000000", "garbage", "+1", "-1", " 12", "12 ", "123Kfoo",
                  "18446744073709551616", "1", "100000", "10m", "1G", "10k", "17179869184G"):
            expected = run(host, key, v, "(+ 1 1)")
            actual = run(guest, key, v, "(+ 1 1)")
            assert expected == actual, (key, v, expected, actual)
            count += 1
    for v in ("18446744073709551615", "18446744073709551608", "17179869183G"):
        for key in (limit, stress):
            assert run(guest, key, v, "42") == run(host, key, v, "42"), (key, v)
            count += 1
    args = ("(trap-error (do (absvector 2000000) allocated) (/. E (error-to-string E)))",
            "(+ 20 22)")
    for exe in (host, guest):
        assert run(exe, limit, "8M", *args) == (0, b"out of memory\n42\n", b"")
    print(count, "settings matched C including diagnostics, heap usable after OOM")

    def stats(exe, expr, size, status):
        env = dict(baseline, SHEN_JIT_STATS="1", SHEN_JIT_SEMISPACE=size)
        p = subprocess.run([exe, "eval", "-e", expr], env=env, timeout=15, capture_output=True, text=True)
        assert p.returncode == status, (p.returncode, p.stderr)
        assert p.stderr.count(" collections, ") == 1, p.stderr
        assert "shen-jit: native code generated: " in p.stderr, p.stderr
        return p.stderr.splitlines()

    expr = "(do (set stats-live (absvector 65535)) (absvector 131071) 42)"
    for exe in (guest, host):
        lines = stats(exe, expr, "8M", 0)
        assert lines[0].endswith("semispace 8192 KB"), lines
        assert "1536 KB large including spares" in lines[1], lines
        assert "512 KB large, 1024 KB spare; stack capacity 512 KB" in lines[2], lines
        assert "live heap " in lines[3] and "absvectors " in lines[3], lines
        assert "roots: " in lines[4] and "symbols published" in lines[5], lines
        assert stats(exe, "(shen-jit.exit 3)", "0", 3)[0].endswith("semispace 32768 KB")
    print("live and spare large blocks, stack and semispace statistics matched C")


test("build/shen-jit")
settings("build/shen-jit", "build/legacy/c-shen-jit")
