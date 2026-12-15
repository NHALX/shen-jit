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

```include
build/perf-history/size.md
```

## Time and memory

```include
build/perf-history/machines.md
```
