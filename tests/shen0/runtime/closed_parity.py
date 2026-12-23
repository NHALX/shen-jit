"""Preserve named slots through native instructions and nested inline markers."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory


def run(exe, out, code, error):
    result = subprocess.run([
        exe, "eval", "-q", "-e", "(set flag 1)", "-e",
        f"(shen-jit.install [defun raw [code raw 0 5 [flag 10 *property-vector*] [{code}] []]])",
        "-e", f'(shen-jit.save-closed "{out}" raw [[] []])'],
        capture_output=True, env=dict(os.environ, SHEN_JIT_MAX_HEAP="1G"), timeout=30)
    assert result.returncode == int(bool(error)), (result, code)
    assert error in result.stderr and out.exists() == (not error), (result, code)
    if out.exists():
        out.unlink()


def check(exe, out):
    # A raw instruction has a different register file. Losing slot 2
    # would turn flag into an unknown global and cause a false refusal.
    run(exe, out, "[const 2 0] [word-number 0 [const 1]] [prim 3 value 2] [return 3]", b"")
    # Reading the property table as a number must fail closed analysis
    # even though the native instruction's output is discarded.
    run(exe, out, "[prim 2 value [const 2]] [word-number 0 2] [return [const 1]]",
        b"requires *property-vector* other than through get, put and unput")
    run(exe, out, "[prim 2 value [const 0]] [inline shen-jit.call-target 2] "
                  "[inline inner 1] [prim 3 shen-jit.function 2] [return 3]", b"")
    run(exe, out, "[prim 2 value [const 0]] [inline outer 2] "
                  "[inline inner 1] [prim 3 shen-jit.function 2] [return 3]",
        b"requires a computed function name")


if __name__ == "__main__":
    c = Path("build/legacy/c-shen-jit")
    with TemporaryDirectory() as tmp:
        for exe in [c, "build/shen0-native"]:
            check(exe, Path(tmp) / "saved")
            print(exe, "closed native operands and nested caller checks passed")
