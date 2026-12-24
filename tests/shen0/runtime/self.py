"""Compile the launcher under both hosts and compare unsigned images."""
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory
import time

BUILD = runpy.run_path("src/runtime/build.py")
STATIC = bool(os.environ.get("STATIC"))
if STATIC:
    elf = runpy.run_path(str(Path(__file__).with_name("static_linux.py")))["elf"]
REFERENCE = Path("build/legacy/c-shen-jit")


def check(root, reverse=False, independent=False):
    image = root / "fresh.img"
    guest = Path("build/shen0-runtime" if independent else "build/shen0-native")
    identity = Path("build/shen0-image.id" if independent else "build/legacy/image.id")
    if STATIC:
        elf(REFERENCE)
        elf(guest)
    subprocess.run([guest, "--stage1", "build/stage0", image], check=True, timeout=90)
    outputs = []
    times = []
    hosts = [[REFERENCE], [guest, "--image", image]]
    for host in hosts[::-1] if reverse else hosts:
        target = root / str(len(outputs))
        start = time.monotonic()
        command = BUILD["command"](target, identity=identity, static=STATIC)
        subprocess.run([*host, *command], check=True, timeout=360, stdout=subprocess.PIPE,
                       env=dict(os.environ, SHEN_JIT_MAX_HEAP="1G"))
        times.append(time.monotonic() - start)
        if STATIC:
            elf(target)
        outputs.append(target.read_bytes())
        print(host[0], len(outputs[-1]), "bytes", round(times[-1], 3), "s")
    if not outputs[0] or outputs[0] != outputs[1]:
        raise ValueError("self-compile images differ or are empty")
    print(BUILD["TARGET"], "stage 1 self-compile matched byte for byte")
    return times[::-1] if reverse else times


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        check(Path(directory))
