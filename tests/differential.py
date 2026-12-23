"""Compare each primitive in two separate processes, compiled and through helpers, optionally against the reference."""
import os
import re
import subprocess
import sys
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from itertools import zip_longest
from pathlib import Path

# d.dir in the Shen driver splits the script name on "/" even on Windows.
SOURCE = Path(__file__).with_suffix(".shen").as_posix()
ADDRESS = re.compile(rb"0x[0-9a-f]+")


def reference_errors(primitive):
    # The frozen C runtime validates invalid Prolog inputs in a different order.
    # Keep both messages and their multiplicities observable in the comparison.
    expected = Counter()
    for line in Path("legacy/tests/diagnostics.tsv").read_bytes().splitlines():
        name, dynamic, static, current, old = line.split(b"\t")
        if name == primitive.encode():
            expected[current, old] = int(static if os.environ.get("STATIC") else dynamic)
    return expected


def differences(jit, slow, reference=None):
    expected = reference_errors(reference) if reference else Counter()
    # The logs contain arbitrary bytes and process-specific addresses.
    with jit.open("rb") as left, slow.open("rb") as right:
        for n, (a, b) in enumerate(zip_longest(left, right, fillvalue=b""), 1):
            if a != b and ADDRESS.sub(b"0x", a) != ADDRESS.sub(b"0x", b):
                case, sep, message = a.rstrip(b"\r\n").partition(b" ! ")
                other, marker, old = b.rstrip(b"\r\n").partition(b" ! ")
                if sep and marker and case == other and expected[message, old]:
                    expected[message, old] -= 1
                    continue
                yield f"line {n}: compiled {a!r}, comparison {b!r}"
    for pair, count in expected.items():
        if count:
            yield f"missing {count} known diagnostic differences for {pair!r}"


def check(shen, directory, primitive):
    base = directory / primitive.encode().hex()
    errors = []
    counts = []
    modes = [("compiled", shen, ".jit", ".out"), ("helpers", shen, ".c", ".cout")]
    if os.environ.get("SHEN_REFERENCE"):
        modes.append(("legacy", os.environ["SHEN_REFERENCE"], ".legacy", ".legacy.out"))
    for mode, binary, suffix, log in modes:
        path = base.with_suffix(suffix)
        path.unlink(missing_ok=True)  # Never compare stale output after a crash.
        env = os.environ.copy()
        if mode == "helpers":
            env["SHEN_JIT_SLOW_PRIMS"] = "1"
        log_path = base.with_suffix(log)
        with log_path.open("wb") as out:
            rc = subprocess.call([binary, "script", SOURCE, path, primitive], env=env,
                                 stdout=out, stderr=subprocess.STDOUT)
        output = log_path.read_bytes()
        summary = re.search(rb"(?m)^(\d+) checks, (\d+) failed\r?$", output)
        count, failures = map(int, summary.groups()) if summary else (0, 0)
        counts.append(count)
        if rc or not count or failures or not path.is_file():
            reason = f"exit {rc}, {count} checks, {failures} failed"
            if not path.is_file():
                reason += ", missing result file"
            errors.append(f"{mode} {reason}, see {log_path}")
            errors.extend(output.decode(errors="replace").splitlines()[:6])

    if not errors:
        if len(set(counts)) != 1:
            errors.append(f"check counts differ: {counts}")
        for mode, _, suffix, _ in modes[1:]:
            reference = primitive if mode == "legacy" else None
            for difference in differences(base.with_suffix(".jit"), base.with_suffix(suffix), reference):
                errors.append(f"{mode}: {difference}")
                if len(errors) >= 3:
                    break
    return counts[0], errors


def main(shen, directory, *primitives):
    os.environ["SHEN_JIT_MAX_HEAP"] = "256M"
    os.environ.pop("SHEN_JIT_SLOW_PRIMS", None)
    directory = Path(directory)
    directory.mkdir(parents=True, exist_ok=True)
    if not primitives:
        primitives = subprocess.check_output([shen, "script", SOURCE, "--list"], text=True).splitlines()
        if not primitives:
            sys.exit("Empty primitive list")
    # Higher arities come last and take longest. Start them first, report in list order.
    names = list(dict.fromkeys([*primitives, "properties"]))
    workers = os.environ.get("DIFFERENTIAL_JOBS", str(min(4, os.cpu_count() or 1)))
    if not workers.isdecimal() or int(workers) < 1:
        sys.exit("DIFFERENTIAL_JOBS must be a positive integer")
    checks = failed = 0
    with ThreadPoolExecutor(max_workers=int(workers)) as pool:
        jobs = {p: pool.submit(check, shen, directory, p) for p in reversed(names)}
        for p in names:
            count, errors = jobs[p].result()
            checks += count
            if errors:
                failed += 1
                print(p + ":", *errors, sep="\n")
    print(f"{checks} checks, {failed} primitives failed")
    return int(failed != 0)


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:]))
