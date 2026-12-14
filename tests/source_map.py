"""Check saved-program maps with the same temporary libraries as the index tests."""

import os
from pathlib import Path
import subprocess
import sys

shen = Path(sys.argv[1]).resolve()
tool = Path("tools/source-map.py").resolve()
work = Path(sys.argv[2]).resolve()
exe = "small app.exe" if os.name == "nt" else "small app"
sidecar = work / (exe + ".shenmap")
project = "mapped.shenmod"


def run(*args, data=b"", success=True):
    result = subprocess.run(args, cwd=work, input=data, capture_output=True)
    assert (result.returncode == 0) == success, result
    return result


def maps(*args, **kwargs):
    return run(sys.executable, tool, "--shen", shen, *args, **kwargs)


(work / project).write_text('''(shen.module (version 1) (name mapped)
  (main mapped.main) (sources tc- "two errors.shen"))''')
src = work / "two errors.shen"
src.write_text('''(shen.x.namespace mapped
  (define inner X -> (hd X))
  (define main -> (+ 1 (inner 1))))''')

for options in ([], ["--open"], ["--closed", "--keep", "mapped.inner"]):
    run(shen, "build", project, "-o", exe, *options)
    assert not sidecar.exists()
    baseline = (work / exe).read_bytes()
    maps("build", project, "-o", exe, *options)
    assert (work / exe).read_bytes() == baseline
    raw = run(work / exe, success=False).stderr.replace(b"\r\n", b"\n")
    assert raw.endswith(b"  in mapped.inner\n  in mapped.main\n"), raw
    expected = (b"  in mapped.inner @ ./two errors.shen:2\n"
                b"  in mapped.main @ ./two errors.shen:3\n")
    assert maps("trace", exe, data=raw).stdout.endswith(expected)
    sidecar.unlink()

maps("create", exe, "--excerpts", project)
archive = sidecar.rename(work / "archived.shenmap")
src.unlink()
# Tracing needs neither the indexed files nor an executable it can launch.
copy = work / "offline copy"
copy.write_bytes(baseline)
args = ["trace", copy.name, "--map", archive]
assert b"    (define inner X -> (hd X))" in maps(*args, data=raw).stdout
copy.write_bytes(baseline[:-1] + bytes([baseline[-1] ^ 1]))
wrong = maps(*args, data=raw, success=False)
assert not wrong.stdout and b"does not match" in wrong.stderr
copy.write_bytes(baseline)
archive.write_bytes(archive.read_bytes()[:-4])
broken = maps(*args, data=raw, success=False)
assert not broken.stdout and b"incomplete" in broken.stderr
print("Saved executable source map checks passed")
