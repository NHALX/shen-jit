# Performance history

How the size, speed and memory of Shen/JIT's releases compare. Every number here comes
from the published release archives, as users install them.

For each machine, choose a measure and two releases: each workload shows how far the
second is from the first, with the spread of its runs and the run's noise, and choosing
a workload shows every run of it in each release. Hover over a mark for its values.
Without JavaScript, the page shows a panel per workload instead, each release relative to
the newest, on a scale every panel of the chart shares.

Timings depend on the machine, so each machine's numbers come from runs on it alone. Its
first run measures every release together, alternating between them. A later run measures
only the new releases, beside two on record: it scales them by how it measured the first
against its record, and is kept only if the second then matches its record. The data, with
every sample, is in the repository's [perf-history](https://github.com/tizoc/shen-jit/blob/main/perf-history)
directory. To measure the releases on your own machine, see
[Measure the performance history](building.md#measure-the-performance-history).

## Executable size

The size of `shen-jit` in each release's archive, which does not depend on where it is measured. Across this chart, releases range from 54% to 101% of 0.19.

```chart
perf-history/charts/size.svg
```

## Time and memory

### Apple M3 Max, macOS arm64, 2026-12-14 to 2026-12-15

macOS 15.8.3. Releases 0.9 to 0.18 ran together on 2026-12-14, each workload 7 times after a checked warm-up, with the tests of kernel 43.7. A later run added 0.19 on 2026-12-15, beside 0.18 and 0.9, on record: its timings are scaled by how it measured 0.18 against its record, and it was kept because 0.9 then matched its record. The newest release of each run also ran a second time: how far its two medians differed is the run's noise, and for a run that added releases, so is how far the release it was checked by moved. A change inside the noise means nothing. The workloads are starting the executable, the kernel's test suite and its extension tests, four problems for the kernel's THORN prover, loading the `datalog`, `http` and `git` libraries, and building a closed numeric program and running it. The counts are what `SHEN_JIT_STATS=1` reported on one more run, which does not depend on the machine's speed. [The data](https://github.com/tizoc/shen-jit/blob/main/perf-history/runs/apple-m3-max-macos-arm64) has every run.

```chart
perf-history/charts/apple-m3-max-macos-arm64.html
```

A workload a release cannot run has no mark for it: load git in 0.9 and 0.10; build numeric in 0.9, 0.10 and 0.11; run numeric in 0.9, 0.10 and 0.11.

### Ryzen 5 5600X VM, Linux x86-64, 2026-12-14 to 2026-12-15

AMD Ryzen 5 5600X 6-Core Processor, Ubuntu 20.04.6 LTS, kernel 5.4.0-216-generic. Releases 0.9 to 0.18 ran together on 2026-12-14, each workload 7 times after a checked warm-up, with the tests of kernel 43.7. A later run added 0.19 on 2026-12-15, beside 0.18 and 0.9, on record: its timings are scaled by how it measured 0.18 against its record, and it was kept because 0.9 then matched its record. The newest release of each run also ran a second time: how far its two medians differed is the run's noise, and for a run that added releases, so is how far the release it was checked by moved. A change inside the noise means nothing. The workloads are starting the executable, the kernel's test suite and its extension tests, four problems for the kernel's THORN prover, loading the `datalog`, `http` and `git` libraries, and building a closed numeric program and running it. The counts are what `SHEN_JIT_STATS=1` reported on one more run, which does not depend on the machine's speed. [The data](https://github.com/tizoc/shen-jit/blob/main/perf-history/runs/ryzen-5-5600x-vm-linux-x86_64) has every run.

```chart
perf-history/charts/ryzen-5-5600x-vm-linux-x86-64.html
```

A workload a release cannot run has no mark for it: load git in 0.9 and 0.10; build numeric in 0.9, 0.10 and 0.11; run numeric in 0.9, 0.10 and 0.11.

```chart
perf-history/charts/explore.html
```
