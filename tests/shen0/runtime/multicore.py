"""Time C and Shen/0 with fixed work on 1, 2 and 4 workers from the repository root.

Run make all bootstrap-c first. Each process warms the workloads before measuring. Worker
startup and shutdown are included for parallel.map, excluded for private GC.
"""
import argparse
import os
from pathlib import Path
import signal
from statistics import median
import subprocess

SOURCE = Path(__file__).with_suffix(".shen")
WORKERS = (1, 2, 4)
WORKLOADS = ("private-gc", "parallel-sort", "fan-out", "buffers", "intern")


def measure(command, workers):
    args = [*command, "eval", "-m", "parallel", "-l", SOURCE]
    for k in workers:
        args.extend(["-e", f"(mc.run {k})"])
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G", SHEN_JIT_PATH=str(Path("lib").resolve()))
    env.pop("SHEN_JIT_GC_STRESS", None)
    child = subprocess.Popen(args, env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                             text=True, start_new_session=True)
    try:
        output, _ = child.communicate(timeout=120)
    except (KeyboardInterrupt, subprocess.TimeoutExpired):
        if os.name == "nt":
            child.kill()
        else:
            os.killpg(child.pid, signal.SIGKILL)
        child.wait()
        raise
    if child.returncode:
        raise SystemExit(output)
    rows = [line.split() for line in output.splitlines() if line.startswith("MEASURE ")]
    if [(name, int(k)) for _, name, k, *_ in rows] != [(n, k) for k in workers for n in WORKLOADS]:
        raise SystemExit("incomplete timings\n" + output)
    for _, name, k, wall, cpu in rows:
        yield name, int(k), float(wall), float(cpu) / float(wall)


def run(c, guest, image, samples):
    commands = {"C": [c], "Shen/0": [guest, "--image", image]}
    times = {}
    for i in range(samples):
        order = WORKERS[i % 3:] + WORKERS[:i % 3]
        for label in list(commands)[::1 if i % 2 == 0 else -1]:
            for name, k, wall, cores in measure(commands[label], order):
                print(i + 1, label, name, k, f"{wall * 1000:.3f} ms {cores:.2f} cores", flush=True)
                times.setdefault((label, name, k), []).append((wall, cores))

    print("workload workers | C ms speedup cores | Shen/0 ms speedup cores | Shen/0 / C")
    for name in WORKLOADS:
        single = {}
        for k in WORKERS:
            columns = [name, str(k)]
            for label in commands:
                wall, cores = map(median, zip(*times[label, name, k]))
                if k == 1:
                    single[label] = wall
                if label == "C":
                    baseline = wall
                columns += ["|", f"{wall * 1000:.3f}", f"{single[label] / wall:.2f}", f"{cores:.2f}"]
            print(*columns, "|", f"{wall / baseline:.3f}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--c", default="build/legacy/c-shen-jit")
    parser.add_argument("--guest", default="build/shen-jit")
    parser.add_argument("--image", default="build/shen-jit.img")
    parser.add_argument("--samples", type=int, default=5)
    args = parser.parse_args()
    if args.samples <= 0:
        parser.error("samples must be positive")
    run(args.c, args.guest, args.image, args.samples)
