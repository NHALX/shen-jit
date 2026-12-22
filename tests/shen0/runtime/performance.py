"""Compare Shen/0 with the C recovery launcher on one quiet native host."""
import argparse
from collections import defaultdict
import math
import os
from pathlib import Path
import runpy
import subprocess
from statistics import median
from tempfile import TemporaryDirectory
import time

import fixture

HERE = Path(__file__).resolve().parent
ROOT = Path.cwd()
SELF = runpy.run_path(str(HERE / "self.py"))
REFERENCE = ROOT / SELF["REFERENCE"]
IMAGE = REFERENCE.with_suffix(".img")
HOSTS = [[REFERENCE], [ROOT / "build/shen0-native", "--image", IMAGE]]
LIMITS = {"suite": 1.05, "stage1": 1.10, "datalog": 1.05, "gc": 1.20}


def run(cmd, **options):
    start = time.monotonic()
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                       timeout=450, **options)
    elapsed = time.monotonic() - start
    if p.returncode:
        raise RuntimeError((cmd, p.returncode, p.stdout[-1024:]))
    return elapsed, p.stdout


def pairs(n, measure):
    for i in range(n):
        order = (0, 1) if i % 2 == 0 else (1, 0)
        samples = {k: measure(k) for k in order}
        yield samples[0], samples[1]


def compare(name, samples, unit):
    c, guest = map(median, zip(*samples))
    if not (0 < c < math.inf and 0 < guest < math.inf):
        raise ValueError((name, samples))
    print(f"{name} C {c:.6f} Shen/0 {guest:.6f} {unit} ratio {guest/c:.4f}")
    return guest / c


def suite(directory):
    def measure(k):
        _, log = run([*HOSTS[k], "eval", "-e", "(set bench-offset 1)",
                      "-e", "(set bench-samples 3)", "-e",
                      f'(load "{ROOT.as_posix()}/tests/bench/suite.shen")'], cwd=directory)
        times = defaultdict(list)
        results = {}
        for line in log.splitlines():
            fields = line.split(b"|")
            if len(fields) != 7 or not fields[1].isdigit():
                continue
            _, sample, group, desc, power, elapsed, value = fields
            key = (group, desc, power)
            times[key].append(float(elapsed))
            results[key, sample] = value
        if len(times) < 98 or len(results) != 3 * len(times) or any(len(v) != 3 for v in times.values()):
            raise ValueError(("incomplete benchmark", len(times), len(results), log[-300:]))
        return {key: min(v) for key, v in times.items()}, results

    ratios = []
    rows = defaultdict(list)
    for (c, a), (guest, b) in pairs(3, measure):
        if a != b:
            raise ValueError(("suite result mismatch", list(a.items() ^ b.items())[:3]))
        valid = {k: guest[k] / c[k] for k in c if min(c[k], guest[k]) >= 0.002}
        ratios.append(math.exp(sum(map(math.log, valid.values())) / len(valid)))
        print("suite", len(c), "rows", len(valid), "timed", ratios[-1])
        for k in valid:
            rows[k].append(valid[k])
    for (group, desc, _), values in sorted(rows.items()):
        print(f"row {median(values):.4f} {group.decode()} | {desc.decode()}")
    return median(ratios)


def datalog(k):
    elapsed, out = run([*HOSTS[k], "eval", "-m", "datalog", "-l",
                        "tests/datalog-generate.shen", "-l", "tests/datalog.shen"])
    if b"9675 checks, 0 failed" not in out:
        raise ValueError(out[-512:])
    print("datalog", k, elapsed)
    return elapsed


def collector_source(static):
    signature = "{i32 --> i32} _" if fixture.MAC else "{i32 --> usize --> i32} _ _"
    modules = fixture.BASE
    services = constants = ""
    if static:
        modules += ("raw", "native", "streams", "threading")
        services = "args raw-linux raw-workers signals"
        constants = f'(constant outgoing.sysv {int(fixture.TARGET == "linux-x86-64")})'
    return f"""({fixture.SYSTEM} {services} buffer-in stream branches region ffi layout vm-memory)
{constants}
(define main {signature} -> (storage.with 1048576))
(define dump.flush {{(slice u8) --> i32}} B -> ({"linux" if fixture.SYSTEM == "windows" else fixture.SYSTEM}.write-prefix B 64))
""" + fixture.identity(REFERENCE) + fixture.modules(modules, static) + (HERE / "collector.shen0").read_text()


def collector(root):
    static = SELF["STATIC"]
    c = REFERENCE.with_name("collector.exe" if os.name == "nt" else "collector")
    if not c.exists():
        run(["make", "-s", "build/legacy/" + c.name])
    if static:
        SELF["elf"](c)
    mac = fixture.MAC
    flags = [] if mac else ["--prune", fixture.TARGET]
    compiler = "macos.shen" if mac else "compile.shen"
    programs = {}
    src = root / "collector.shen0"
    # collector.c opens build/shen-jit.img, even in a replacement tree
    # where only c-shen-jit.img carries the C objects' build ID.
    (root / "build").mkdir()
    (root / "build/shen-jit.img").write_bytes(IMAGE.read_bytes())
    source = collector_source(static)
    for n in (0, 500):
        src.write_text(source.replace("#collections", str(n)))
        target = root / (f"gc-{n}" + (".exe" if fixture.WIN else ""))
        run([*HOSTS[0], "script", "tools/shen0/" + compiler, "--unsafe", *flags, src, target])
        if static:
            SELF["elf"](target)
        fixture.executable(target)
        programs[1, n] = [target]
        programs[0, n] = [c, "collect"] if n else [c]

    def measure(k):
        times = []
        for n in (0, 500):
            with IMAGE.open("rb") as stream:
                times.append(run(programs[k, n], stdin=stream, cwd=root)[0])
        return (times[1] - times[0]) * 1e6 / 500
    return compare("gc", pairs(7, measure), "us")


def rotating(k):
    _, out = run([*HOSTS[k], "eval", "-m", "parallel", "-l", HERE / "multicore.shen",
                  "-l", HERE / "rotating.shen", "-e",
                  "(do (rotating.run 100000) (rotating.run 10000000) (lookup.run 512) true)"])
    rows = [line.split() for line in out.splitlines() if line.startswith(b"DICT ")]
    names = [line.split() for line in out.splitlines() if line.startswith(b"KEYS 512 ")]
    if len(rows) != 2 or len(names) != 1:
        raise ValueError(out[-512:])
    return [1000 * float(x) for x in (*rows[1][1:], names[0][2])]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bench-dir", type=Path, default=Path(".deps/shen-scheme-src"))
    parser.add_argument("--independent", action="store_true", help="measure the production launcher")
    args = parser.parse_args()
    if args.independent:
        HOSTS[1] = [ROOT / "build/shen-jit"]
    if SELF["STATIC"]:
        for command in HOSTS:
            SELF["elf"](command[0])
    os.environ["SHEN_JIT_MAX_HEAP"] = "1G"
    results = {"suite": suite(args.bench_dir)}
    check = SELF["check"]
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        results["stage1"] = compare("stage1", (check(root, i == 1, args.independent) for i in range(3)), "s")
        results["datalog"] = compare("datalog", pairs(5, datalog), "s")
        results["gc"] = collector(root)
    samples = list(pairs(5, rotating))
    for i, name in enumerate(("dict-read", "dict-write", "intern-512")):
        compare(name, [(a[i], b[i]) for a, b in samples], "ms")
    for key, ratio in results.items():
        print(f"gate {key} {ratio:.5f} limit {LIMITS[key]:.2f}")
    if any(not results[k] <= limit for k, limit in LIMITS.items()):
        raise SystemExit("performance gate failed")


if __name__ == "__main__":
    main()
