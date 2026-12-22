"""Bootstrap from a seed launcher and the release tree's lowerer and port inputs."""
import argparse
from hashlib import sha256
import os
from pathlib import Path
import runpy
import shutil
import subprocess
from tempfile import TemporaryDirectory

BUILD = runpy.run_path("src/runtime/build.py")


def check(root, host, kernel):
    # Make the toolchain unavailable even on a development machine. macOS
    # requires a signature before executing a generated ARM64 Mach-O.
    env = dict(os.environ, PATH="", SHEN_JIT_PATH="lib", SHEN_JIT_MAX_HEAP="1G")
    env.pop("SHEN_JIT_IMAGE", None)

    def run(*command):
        subprocess.run(command, env=env, check=True, timeout=360, stdout=subprocess.DEVNULL)

    suffix = BUILD["SUFFIX"]
    built = Path("build")
    identity = built / "shen0-image.id"
    expected = identity.read_bytes() + bytes(16)
    run(built / ("shen0-jit" + suffix), "eval", "-e", "(+ 1 2)")
    # Reject an otherwise valid image with only its build ID or primitive
    # checksum changed, even when no recovery build is present.
    run(built / ("shen0-runtime" + suffix), "--image", built / "shen0-jit.img", "eval", "-e", "1")
    original = (built / "shen0-jit.img").read_bytes()
    if original[8:40] != expected:
        raise ValueError("launcher did not use the requested build ID")
    bad = root / "bad.img"
    for offset in (8, 112):
        image = bytearray(original)
        image[offset] ^= 1
        bad.write_bytes(image)
        result = subprocess.run([built / ("shen0-runtime" + suffix), "--image", bad, "eval", "-e", "1"],
                                env=env, timeout=30)
        if result.returncode != 1:
            raise ValueError(f"bad image at offset {offset} returned {result.returncode}")
    for generation in "BCD":
        out = root / generation
        stage = out / "stage0"
        stage.mkdir(parents=True)
        runtime = out / ("runtime" + suffix)
        image = out / "shen-jit.img"
        run(host, *BUILD["command"](runtime, identity=identity, static=bool(os.environ.get("STATIC"))))
        run(host, "script", "src/lowerer/stage0.shen", str(kernel) + "/", str(stage) + "/")
        runtime.chmod(0o755)
        if BUILD["MAC"]:
            run(shutil.which("codesign"), "--sign", "-", "--identifier", "shen0.runtime", runtime)
        run(runtime, "--stage1", stage, image)
        host = out / ("shen-jit" + suffix)
        launcher = runtime.read_bytes() + image.read_bytes()
        host.write_bytes(launcher)
        host.chmod(0o755)
        run(host, "eval", "-e", "(+ 1 2)")
        print(generation, len(launcher), sha256(launcher).hexdigest(), flush=True)
    for name in ("runtime" + suffix, "shen-jit.img", "shen-jit" + suffix):
        if (root / "C" / name).read_bytes() != (root / "D" / name).read_bytes():
            raise ValueError(f"bootstrap C and D differ in {name}")
    print(BUILD["TARGET"], "bootstrap C and D matched byte for byte")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", type=Path, default=Path("build/shen-jit" + BUILD["SUFFIX"]))
    parser.add_argument("--kernel", type=Path, default=Path(".deps/kernel/klambda"))
    args = parser.parse_args()
    host = Path(shutil.which(str(args.host)) or args.host).resolve()
    with TemporaryDirectory() as directory:
        check(Path(directory), host, args.kernel)
