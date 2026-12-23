"""Exercise profiling on the default launcher."""
import os
from pathlib import Path
import re
import subprocess
from tempfile import TemporaryDirectory

HEADER = rb"shen-jit: profile of (\d+) samples over \d+\.\d\d s of CPU time"
LINE = rb"\s*\d+\.\d%\s+(\d+)  (.+)"


def run(*args, profile=True):
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G")
    if profile:
        env["SHEN_JIT_PROFILE"] = "1"
    else:
        env.pop("SHEN_JIT_PROFILE", None)
    result = subprocess.run(["build/shen-jit", *args], env=env, capture_output=True,
                            timeout=60, check=True)
    if not profile:
        assert b"shen-jit: profile of" not in result.stderr
        return
    rows = result.stderr.splitlines()
    head = re.fullmatch(HEADER, rows[0])
    assert head and len(rows) <= 31, rows
    entries = [re.fullmatch(LINE, row) for row in rows[1:]]
    assert all(entries), rows
    counts = [int(entry[1]) for entry in entries]
    assert counts == sorted(counts, reverse=True), rows
    assert sum(counts) <= int(head[1]), rows
    names = [entry[2] for entry in entries]
    assert len(names) == len(set(names)), rows
    return names


with TemporaryDirectory() as tmp:
    path = Path(tmp) / "tak.shen"
    path.write_text("""(define tak X Y Z -> (if (not (< Y X)) Z
        (tak (tak (- X 1) Y Z) (tak (- Y 1) Z X) (tak (- Z 1) X Y))))
(tak 30 20 10)
""")
    run("eval", "-e", "42", profile=False)
    run("eval", "-e", "(shen-jit.exit 0)")
    assert run("script", path)[0] == b"tak"
    print("sampling, aggregation, default silence and explicit exit passed")


def mapped_size(slow):
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G", SHEN_JIT_PERF_MAP="1")
    env.pop("SHEN_JIT_SLOW_PRIMS", None)
    if slow:
        env["SHEN_JIT_SLOW_PRIMS"] = "1"
    definition = "(define diag-probe X -> (if (and (cons? X) (= (hd X) 41)) (+ 1 (hd X)) 0))"
    with subprocess.Popen(["build/shen-jit", "eval", "-e", definition,
                           "-e", "(diag-probe [41])"], env=env, stdout=subprocess.PIPE) as child:
        path = Path(f"/tmp/perf-{child.pid}.map")
        try:
            out, _ = child.communicate(timeout=30)
            assert child.returncode == 0 and out.endswith(b"42\n"), out
            rows = re.findall(rb"^([0-9a-f]+) ([0-9a-f]+) diag-probe$", path.read_bytes(), re.M)
            assert len(rows) == 1 and int(rows[0][0], 16) > 0, rows
            path.unlink()
            return int(rows[0][1], 16)
        finally:
            if child.poll() is None:
                child.kill()


normal, slow = mapped_size(False), mapped_size(True)
assert normal > 0 and slow > 0 and normal != slow, (normal, slow)
print("perf map and forced primitive dispatch passed")

# Stage 1 creates a JIT, but does not start the launcher's sampling timer.
with TemporaryDirectory() as tmp:
    env = dict(os.environ, SHEN_JIT_PERF_MAP="1", SHEN_JIT_PROFILE="1")
    with subprocess.Popen(["build/shen-jit", "--stage1", "build/stage0",
                           str(Path(tmp) / "boot.img")], env=env, stderr=subprocess.PIPE) as child:
        path = Path(f"/tmp/perf-{child.pid}.map")
        _, err = child.communicate(timeout=45)
        assert child.returncode == 0 and not re.search(HEADER, err), err
        assert re.search(rb"^[0-9a-f]+ [0-9a-f]+ .", path.read_bytes(), re.M)
        path.unlink()
print("stage 1 perf map without sampling passed")
