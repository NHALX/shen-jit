"""Compare each primitive in two separate processes, compiled and through C."""
import os
import re
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from itertools import zip_longest
from pathlib import Path

# d.dir in the Shen driver splits the script name on "/" even on Windows.
SOURCE = Path(__file__).with_suffix(".shen").as_posix()
ADDRESS = re.compile(rb"0x[0-9a-f]+")


def differences(jit, slow):
    # The logs contain arbitrary bytes and process-specific addresses.
    with jit.open("rb") as left, slow.open("rb") as right:
        for n, (a, b) in enumerate(zip_longest(left, right, fillvalue=b""), 1):
            if a != b and ADDRESS.sub(b"0x", a) != ADDRESS.sub(b"0x", b):
                yield f"line {n}: compiled {a!r}, C {b!r}"


def check(shen, directory, primitive):
    base = directory / primitive.encode().hex()
    errors = []
    counts = []
    for mode, suffix, log in (("compiled", ".jit", ".out"), ("C", ".c", ".cout")):
        path = base.with_suffix(suffix)
        path.unlink(missing_ok=True)  # Never compare stale output after a crash.
        env = os.environ.copy()
        if mode == "C":
            env["SHEN_JIT_SLOW_PRIMS"] = "1"
        log_path = base.with_suffix(log)
        with log_path.open("wb") as out:
            rc = subprocess.call([shen, "script", SOURCE, path, primitive], env=env,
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
        if counts[0] != counts[1]:
            errors.append(f"check counts differ: {counts}")
        for difference in differences(base.with_suffix(".jit"), base.with_suffix(".c")):
            errors.append(difference)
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
