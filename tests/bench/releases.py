"""Compare two Shen/JIT executables and their installed libraries on macOS or Linux."""
import argparse
import functools
import hashlib
import json
import math
import os
from pathlib import Path
import platform
import statistics
import subprocess
import sys
import tempfile

import independent

NUMERIC = independent.REPO / 'tests/bench/numeric-typed.shenmod'
METRICS = ('wall_ms', 'cpu_ms', 'peak_rss_mib')


RUSAGE = independent.REPO / 'tests/bench/rusage.c'


@functools.lru_cache(maxsize=None)
def helper():
    """rusage.c, built once for its source into build/bench/ with $CC or cc."""
    source = RUSAGE.read_bytes()
    exe = independent.REPO / 'build/bench' / f'rusage-{hashlib.sha256(source).hexdigest()[:12]}'
    if not exe.exists():
        exe.parent.mkdir(parents=True, exist_ok=True)
        tmp = exe.with_name(exe.name + f'.{os.getpid()}')
        subprocess.run([os.environ.get('CC', 'cc'), '-O2', '-o', str(tmp), str(RUSAGE)], check=True)
        tmp.replace(exe)
    return exe


def measure(command, cwd, stdin, ok):
    # rusage.c forks the command and times it, so that its peak is its own and not Python's. A
    # pipe can fill before the command exits: its input and output are files.
    with tempfile.TemporaryFile() as src, tempfile.TemporaryFile() as dst, \
            tempfile.NamedTemporaryFile('r') as result:
        src.write(stdin.encode())
        src.seek(0)
        p = subprocess.run([str(helper()), result.name] + [str(c) for c in command],
                           cwd=cwd, stdin=src, stdout=dst, stderr=subprocess.STDOUT)
        dst.seek(0)
        output = dst.read().decode(errors='replace')
        if p.returncode:
            raise ValueError(f'{command}: rusage failed\n{output[-2000:]}')
        code, wall_ns, cpu_us, rss = map(int, result.read().split())
    if code:
        raise ValueError(f'{command} exited {code}\n{output[-2000:]}')
    if not ok(output):
        raise ValueError(f'{command} failed its output check\n{output[-2000:]}')
    return wall_ns / 1e6, cpu_us / 1000, rss / (1048576 if sys.platform == 'darwin' else 1024)


def checks(output):
    rows = [line.split() for line in output.splitlines() if line.strip()]
    names = ['matmul', 'mandelbrot', 'spectral', 'nbody', 'heat']
    if ([row[0] for row in rows] != names or
            any(len(row) != 5 or row[2:4] != ['s', 'check'] or not math.isfinite(float(row[4]))
                for row in rows)):
        raise ValueError(f'invalid numeric results: {output[-500:]}')
    return [row[4] for row in rows]


def summary(samples):
    return {key: {'median': statistics.median(values), 'samples': values}
            for key, values in zip(METRICS, zip(*samples))}


def workloads(work):
    """The workloads as (cwd, args, stdin, ok), in order, over the kernel's copies in work. The
    caller adds 'run numeric', which runs what 'build numeric' writes."""
    jobs = independent.workloads(work, None, 0, work)
    jobs['startup'] = (work, ['eval', '-e', '1'], '', lambda s: s.strip() == '1')
    del jobs['contract examples']  # Older binaries may predate some contracts.
    for name in ('datalog', 'http', 'git'):
        jobs['load ' + name] = (work, ['eval', '-m', name, '-e', '(+ 1 2)'], '', lambda s: s.strip() == '3')
    jobs['build numeric'] = (work, ['build', str(NUMERIC), '--closed', '-o'], '', lambda s: True)
    return jobs


def compare(bins, kernel, rounds, work):
    stlibs = independent.prepare_kernel(kernel, bins, work)
    jobs = workloads(work)
    programs = [work / 'numeric-0', work / 'numeric-1']
    report = {'platform': platform.system(), 'machine': platform.machine(), 'rounds': rounds,
              'kernel': str(kernel), 'binaries': [], 'workloads': {}}
    for b in bins:
        report['binaries'].append({'path': b, 'bytes': Path(b).stat().st_size,
                                   'sha256': hashlib.sha256(Path(b).read_bytes()).hexdigest()})

    # A child's peak on Linux starts from what rusage.c holds when it forks: /bin/true shows how
    # much that is. This is a reference, not an additive cost.
    if sys.platform == 'linux' and Path('/bin/true').exists():
        report['launcher_rss_mib'] = measure(['/bin/true'], work, '', lambda s: True)[2]

    def numeric_ok(output):
        values = checks(output)
        expected = report.setdefault('numeric_checks', values)
        if values != expected:
            raise ValueError(f'numeric results changed from {expected} to {values}')
        return True

    jobs['run numeric'] = (work, [], '', numeric_ok)

    for name, (cwd, args, stdin, ok) in jobs.items():
        samples = [[], []]
        for r in range(-1, rounds):  # One checked warm-up pair.
            for i in ((1, 0) if r % 2 else (0, 1)):
                b = bins[i]
                exe = stlibs[b] if name.startswith('THORN') else b
                cmd = [exe] + args
                if name == 'build numeric':
                    programs[i].unlink(missing_ok=True)
                    cmd.append(str(programs[i]))
                elif name == 'run numeric':
                    cmd = [str(programs[i])]
                row = measure(cmd, cwd, stdin, ok)
                if r >= 0:
                    samples[i].append(row)
        report['workloads'][name] = [summary(values) for values in samples]
    for binary, program in zip(report['binaries'], programs):
        binary['closed_bytes'] = program.stat().st_size
    return report


def table(report):
    a, b = report['binaries']
    print(f"Baseline {a['path']}\nCandidate {b['path']}\n")
    print('| Bytes | Baseline | Candidate |')
    print('| --- | ---: | ---: |')
    for label, key in [('Shen/JIT', 'bytes'), ('Closed numeric', 'closed_bytes')]:
        print(f'| {label} | {a[key]:,} | {b[key]:,} |')
    print(f"\nMedians over {report['rounds']} timed runs per binary, baseline → candidate\n")
    print('| Workload | Wall (ms) | CPU (ms) | Peak RSS (MiB) |')
    print('| --- | ---: | ---: | ---: |')
    for name, (a, b) in report['workloads'].items():
        cells = [f"{a[k]['median']:.2f} → {b[k]['median']:.2f}" for k in METRICS]
        print(f"| {name} | " + ' | '.join(cells) + ' |')
    if 'launcher_rss_mib' in report:
        print(f"\nLinux reported {report['launcher_rss_mib']:.2f} MiB for /bin/true. "
              "Near this floor, peak RSS may reflect the launcher.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('baseline', type=Path)
    parser.add_argument('candidate', type=Path)
    parser.add_argument('--kernel', type=Path, default=independent.REPO / '.deps/kernel')
    parser.add_argument('--rounds', type=int, default=7, help='timed pairs per workload (default 7)')
    parser.add_argument('--json', action='store_true', help='print JSON instead of Markdown')
    args = parser.parse_args()
    if sys.platform not in ('darwin', 'linux'):
        parser.error('per-child CPU and peak RSS measurement requires macOS or Linux')
    if args.rounds < 1:
        parser.error('rounds must be positive')
    bins = [str(p.resolve()) for p in (args.baseline, args.candidate)]
    # Use the installed images, libraries and default heap settings in both runs.
    for key in list(os.environ):
        if key.startswith('SHEN_JIT_'):
            del os.environ[key]
    try:
        with tempfile.TemporaryDirectory(prefix='shen-bench-') as tmp:
            report = compare(bins, args.kernel.resolve(), args.rounds, Path(tmp))
    except subprocess.CalledProcessError as e:
        sys.exit(f'{e}\n{e.stderr.decode(errors="replace")[-2000:]}')
    except (OSError, ValueError) as e:
        sys.exit(str(e))
    if args.json:
        print(json.dumps(report, indent=2))
    else:
        table(report)


if __name__ == '__main__':
    main()
