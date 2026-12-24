"""Build the independent Shen/0 launcher from the repository root."""
import argparse
import os
from pathlib import Path
import platform
import subprocess

MAC = platform.system() == "Darwin"
WINDOWS = os.name == "nt"
SUFFIX = ".exe" if WINDOWS else ""
SYSTEM = "windows" if WINDOWS else "macos" if MAC else "linux"
TARGET = SYSTEM + "-" + {"arm64": "arm64", "aarch64": "arm64", "x86_64": "x86-64"}[platform.machine().lower().replace("amd64", "x86_64")]


def command(output, checked=True, identity="build/shen0-image.id", runner=False, static=False):
    return ["script", "tools/shen0/runtime.shen", "--unsafe", *(["--smt"] if checked else []),
            *(["--static"] if static else []), *(["--runner"] if runner else []), TARGET, identity, output]


def executable(output):
    print(TARGET, output, output.stat().st_size, "unsigned bytes")
    output.chmod(0o755)
    if MAC:
        subprocess.run(["codesign", "--sign", "-", "--identifier", "shen0.runtime", output],
                       check=True, timeout=15)


def build(output, checked, static=False, *, reference=False):
    output.parent.mkdir(parents=True, exist_ok=True)
    seed = Path("build/shen-jit" + SUFFIX)
    identity = "build/legacy/image.id" if reference else "build/shen0-image.id"
    subprocess.run([seed, *command(output, checked, identity, static=static)], check=True, timeout=90,
                   env=dict(os.environ, SHEN_JIT_MAX_HEAP="1G"))
    executable(output)


def launcher(output, checked, static=False, *, reference=False):
    build(output, checked, static, reference=reference)
    image = "build/legacy/c-shen-jit.img" if reference else "build/shen-jit.img"
    with output.open("ab") as out:
        out.write(Path(image).read_bytes())


if __name__ == "__main__":
    args = argparse.ArgumentParser(description=__doc__)
    args.add_argument("--static", action="store_true")
    args.add_argument("--reference", action="store_true", help="use the legacy image and build ID")
    args.add_argument("--checked", action="store_true")
    args.add_argument("-o", "--output", type=Path, default=Path("build/shen0-native" + SUFFIX))
    opts = args.parse_args()
    launcher(opts.output, opts.checked or opts.static, opts.static, reference=opts.reference)
