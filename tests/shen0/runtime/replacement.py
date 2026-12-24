"""Run production targets with the independent launcher in a disposable tree.

Run make generated build/tools/native.shen first. To test another host, use --stage NEW_DIRECTORY,
transfer the staged directory and run this file there with --run-staged.
For static Linux pass --static at execution time in a fresh stage.
The host only needs the normal production build and test dependencies.
"""
import argparse
import os
from pathlib import Path
import shutil
import signal
import sys
import subprocess
from tempfile import TemporaryDirectory

import static_linux


def stage(root, deps):
    root.mkdir()
    if Path("legacy").is_dir():
        shutil.copytree("legacy", root / "legacy")
    for name in ("contract", "docs", "example-apps", "include", "lib", "src", "tests", "tools", "vendor"):
        shutil.copytree(name, root / name, ignore=shutil.ignore_patterns("__pycache__"))
    for name in ("Makefile", "VERSION", "generated.sha256"):
        shutil.copy2(name, root / name)
    if Path(deps / "shen-jit").is_dir():
        shutil.copytree(deps / "shen-jit", root / ".deps/shen-jit")
    for name in ("kernel", "tree-sitter", "tree-sitter-c"):
        shutil.copytree(deps / name, root / ".deps" / name)
    for pattern in ("tools/*.shen", "stage0/*.sbc", "stage0/*.forms", "port/*.kl", "bench/programs.sbc",
                    "kl/ops.sbc", "stlib/stlib.kl"):
        for path in Path("build").glob(pattern):
            out = root / "generated" / path.relative_to("build")
            out.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(path, out)
    if not (root / "generated/stage0").is_dir():
        raise SystemExit("run make generated before staging")


def run(root, *command, stress=False):
    print("+", *command, flush=True)
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G")
    if stress:
        env["SHEN_JIT_GC_STRESS"] = "1"
    process = subprocess.Popen(command, cwd=root, start_new_session=True, env=env,
                               stdout=subprocess.PIPE if stress else None)
    try:
        out, _ = process.communicate(timeout=300 if stress else 1200)
        if stress:
            print(out.decode(errors="replace"))
            if b"93 passed, 0 failed (isolates)" not in out.splitlines():
                raise SystemExit("incomplete isolate stress run")
        if process.returncode:
            raise SystemExit(process.returncode)
    except (KeyboardInterrupt, subprocess.TimeoutExpired):
        if os.name == "nt":
            subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], check=False)
        else:
            os.killpg(process.pid, signal.SIGKILL)
        process.wait()
        raise


def gate(root, targets, stress, static=False):
    build = root / "build"
    if build.exists() or not (root / "generated/stage0").is_dir():
        raise SystemExit("need a fresh staged tree without a build directory")
    if static and sys.platform != "linux":
        raise SystemExit("--static requires Linux")
    make = ["make", "STATIC=1"] if static else ["make"]
    flags = ["--static"] if static else []
    win = os.name == "nt"
    suffix = ".exe" if win else ""
    reference = (root / "legacy/Makefile").is_file()
    if reference:
        run(root, *make, "test-legacy")
    run(root, *make, "check-generated")
    run(root, *make, "check-bootstrap" if "test-core" in targets else "bootstrap", "CC=false")
    run(root, *make, "all", "stlib", "CC=false")
    for source, name in (("shen0-runtime", "runtime"), ("shen0-jit.img", "shen-jit.img"),
                         ("shen0-release/shen-jit", "shen-jit"),
                         ("shen0-release/shen-jit-stlib", "shen-jit-stlib")):
        ext = "" if name.endswith(".img") else suffix
        if (build / (source + ext)).read_bytes() != (build / (name + ext)).read_bytes():
            raise ValueError(f"unexpected production artifact: {name}")
    if static and reference:
        static_linux.launcher(build / "legacy/c-shen-jit")
    run(root, "python3", "-B", "tests/shen0/runtime/release.py", *flags)
    if "test-core" in targets:
        run(root, sys.executable, "-B", "tests/shen0/runtime/runtime_input.py")
    if reference and "test-core" in targets:
        run(root, *make, "build/legacy/pack-runtime")
        run(root, "python3", "-B", "tests/shen0/runtime/pack.py")
        # Use the C image identity for differential probes and fragment exchange.
        if not static:
            run(root, *make, "build/ffi_test.dll" if win else "build/ffi_test.so")
        run(root, "python3", "-B", "src/runtime/build.py", "--checked", "--reference", *flags)
        probes = ["fragments"]
        if static:
            static_linux.launcher(build / "shen0-native")
            probes.append("closed_parity")
        else:
            probes.append("memory_parity")
            if not win:
                probes.extend(("service_parity", "image_parity",
                               "closed_parity", "jit_parity"))
        for test in probes:
            run(root, "python3", "-B", f"tests/shen0/runtime/{test}.py")
    run(root, *make, "-k", "BOOTSTRAP=build/shen-jit", *targets)
    if not static and ("test-core" in targets or "test-ffi" in targets):
        run(build, str((build / ("shen-jit" + suffix)).resolve()), "eval", "-m", "ffi", "-l", "../tests/shen0/runtime/workers.shen")
    if "test-core" in targets:
        if not static:
            run(root, sys.executable, "-B", "tests/shen0/runtime/publication.py")
        test = "pe" if win else "runtime/profile"
        run(root, sys.executable, "-B", f"tests/shen0/{test}.py")
    if stress:
        hosts = ["build/shen-jit"]
        if reference:
            hosts.insert(0, "build/legacy/c-shen-jit")
        for exe in hosts:
            run(root, exe + suffix, "eval", "-l", "tests/isolates.shen", stress=True)
        if static:
            for exe in hosts:
                static_linux.stops(root / exe, 10)
        elif win:
            for exe in hosts:
                run(root, sys.executable, "tests/ctrlc_windows.py", exe + suffix)
        else:
            run(root, "python3", "-B", "tests/shen0/runtime/stops.py", "--rounds", "10", *hosts)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--stage", type=Path)
    mode.add_argument("--run-staged", action="store_true")
    parser.add_argument("--static", action="store_true", default=bool(os.environ.get("STATIC")),
                        help="verify static Linux launchers and the static C reference")
    parser.add_argument("--stress", action="store_true", help="also stress isolates and live shutdown on both launchers")
    parser.add_argument("--deps", type=Path, default=Path(".deps"))
    parser.add_argument("targets", nargs="*", default=["test-core", "test-libs"])
    args = parser.parse_args()
    if args.run_staged:
        gate(Path.cwd(), args.targets, args.stress, args.static)
    elif args.stage:
        stage(args.stage, args.deps)
    else:
        with TemporaryDirectory() as tmp:
            root = Path(tmp) / "replacement"
            stage(root, args.deps)
            gate(root, args.targets, args.stress, args.static)
