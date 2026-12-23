"""Exercise failed transfers, pressure and saved adopted objects on both launchers."""
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory


def run(command, *args, **settings):
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="16M", SHEN_JIT_GC_STRESS="1")
    env.update(settings)
    return subprocess.check_output([*command, *args], timeout=120, env=env)


source = Path(__file__).with_name("messages.shen")
native = sys.argv[1] if len(sys.argv) > 1 else "build/shen0-native"
reference = "build/legacy/c-shen-jit"
check = """(let X (value *fg.saved*)
               S (nth 2 X)
            (and (= 22 (shen-jit.u8 (hd X) 1))
                 (= "q" (pos S 262143))))"""

with TemporaryDirectory() as directory:
    for exe in (reference, native):
        image = str(Path(directory) / "fragment.img")
        out = run([exe], "--save", image, "eval", "-l", source)
        assert b"fragment ownership passed" in out
        for reader in (reference, native):
            assert run([reader], "eval", "-e", check, SHEN_JIT_IMAGE=image).strip() == b"true"
        print(exe, "fragment ownership, rollback, reclamation and image exchange passed")
