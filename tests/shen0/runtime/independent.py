"""Build five generations from source. Only a complete launcher crosses generations."""
from hashlib import sha256
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

EXE = ".exe" if os.name == "nt" else ""


def executable(name):
    found = shutil.which(name)
    if not found:
        raise SystemExit(f"missing bootstrap host {name}, run make deps deps-scheme")
    return Path(found).resolve()


def build(root, host, composer, kernel, baseline, scheme):
    root.mkdir()
    for path in ("Makefile", "VERSION", "generated.sha256", "tools/pack-runtime.shen",
                 "tests/shen0/runtime/host.shen", "tests/kl/ops.kl", "tests/bench/programs.kl"):
        (root / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(path, root / path)
    for path in ("src/port", "src/lowerer", "src/runtime", "tools/shen0", "lib"):
        shutil.copytree(path, root / path, ignore=shutil.ignore_patterns("*.c", "__pycache__"))

    # Do not inherit overrides or the parent make's jobserver. The host
    # commands get an empty PATH. Make itself needs the system utilities.
    env = os.environ.copy()
    for key in ("MAKEFLAGS", "MAKEOVERRIDES", "MFLAGS", "SHEN_JIT_IMAGE", "SHEN_JIT_PATH"):
        env.pop(key, None)
    env["SHEN_JIT_MAX_HEAP"] = "1G"
    cmd = ["make", "-s", "CC=false", "CHECK_INDEPENDENT=1", f"KERNEL_KL={kernel.as_posix()}",
           f"SHEN0_HOST={host.as_posix()}", f"BOOTSTRAP={host.as_posix()}"]
    if scheme:
        cmd += ["SCHEME_BOOTSTRAP=1", f"SHEN_SCHEME={host.as_posix()}",
                f"COMPOSE_SRC={composer.as_posix()}"]
    else:
        cmd += [f"SHEN_COMPOSE={composer.as_posix()}"]
    out = root / "build"
    subprocess.run([*cmd, "build/port/overrides.shen"], cwd=root, env=env, check=True, timeout=120)
    if baseline and sha256((out / "port/overrides.shen").read_bytes()).hexdigest() != baseline["port/overrides.shen"]:
        raise SystemExit(f"{root.name} composer differs from X before lowering")
    subprocess.run([*cmd, "all", "check-generated"], cwd=root, env=env, check=True, timeout=900)
    files = ["port/overrides.shen", "generated.sha256", "shen0-image.id", "shen0-jit.img",
             "shen0-release/runner.delta", "shen0-jit" + EXE,
             "shen0-release/shen-jit" + EXE, "shen-jit" + EXE]
    for role in ("shen0-runtime", "shen0-runner"):
        files.extend([role + EXE + ".unsigned", role + EXE])
        if sys.platform == "darwin":
            subprocess.run(["codesign", "--verify", out / role], check=True)
    for pattern in ("overrides/*.shen", "port/*.kl", "stage0/*.sbc", "stage0/*.forms"):
        files.extend(sorted(str(p.relative_to(out)) for p in out.glob(pattern)))
    launcher = out / ("shen-jit" + EXE)
    env.update(PATH="", SHEN_JIT_PATH="lib")
    if root.name in ("B", "X"):
        driver = ["tools/shen0/scheme.shen"] if scheme else []
        subprocess.run([host, "script", *driver, "tests/shen0/runtime/host.shen"],
                       cwd=root, env=env, check=True, timeout=120)
    result = subprocess.check_output([launcher, "eval", "-e", "(+ 20 22)"],
                                     env=env, cwd=root, timeout=30)
    if result.strip() != b"42":
        raise SystemExit(f"{root.name} launcher returned {result!r}")
    hashes = {name: sha256((out / name).read_bytes()).hexdigest() for name in files}
    print(root.name, hashes[launcher.name], flush=True)
    return launcher, hashes


def check(tmp, seed, scheme, binary, sources, kernel):
    baseline = None
    for host, names in ((scheme, "XY"), (seed, "BCD")):
        for name in names:
            composer = sources if name == "X" else binary
            host, hashes = build(tmp / name, host, composer, kernel, baseline, name == "X")
            if baseline is None:
                baseline = hashes
            if hashes != baseline:
                changed = [k for k in hashes.keys() | baseline.keys() if hashes.get(k) != baseline.get(k)]
                raise SystemExit(f"{name} differs from X in {sorted(changed)}")
    print(f"B == C == D == X == Y ({len(baseline)} files per generation)")


if __name__ == "__main__":
    with TemporaryDirectory() as directory:
        check(Path(directory), *map(executable, sys.argv[1:4]),
              *[Path(arg).resolve(strict=True) for arg in sys.argv[4:]])
