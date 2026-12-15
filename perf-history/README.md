# Performance history data

The data behind the guide's Performance history page, `docs/performance-history.md`.
Only the data is committed: `make guide` writes the page's charts and the sections made from
the data into `build/perf-history/`, which the page includes, and `make check-docs` fails
if the data does not render. The guide's building page says how to add to it.

- `sizes.json`: each release's archive sizes, from the archives alone. For each version
  under `releases`, `date` is the tag's and `platforms` gives, for each archive,
  `archive_bytes`, `shen_jit_bytes` and `stlib_bytes`.
- `runs/MACHINE-PLATFORM/SERIES/VERSION.json`: a release's results on one machine, from a
  run of `tests/bench/history.py measure`, never rewritten. A `full` run times every
  release it names together and starts a series, named for its date. An `append` run
  times only the releases its series lacks, beside two `references` on record: the page
  scales the new releases' times by how the run measured the first reference against
  its record, and the run was kept because the second then matched its record. The page
  shows each machine's latest series.

A release's file has:

- `version`.
- `run`: what the run was. `id`, its date, with `-2` and so on for a later run on the same
  day; `date`; `kind`, `full` or `append`; `series`; `references`, for an append run; the
  `machine` it ran on, with the name it was given, its CPU, operating system and release
  platform; the `harness`, a hash of the workloads' sources, the kernel whose tests it ran,
  and the timed rounds; `memory`, what the memory figures are: the peak resident set, or on
  Windows the peak working set; and on Linux `launcher_rss_mib`, the peak reported for
  `/bin/true`, where every peak starts: each run is started by `tests/bench/rusage.c`,
  which is small, as a child on Linux starts from the peak of the process that forks it.
- `release`: the kernel it reports, the executable's bytes and SHA-256, the size of the
  closed numeric program it built, and that program's results.
- `workloads`: for each workload, either `unavailable`, with the error of the warm-up
  run, or `wall_ms`, `cpu_ms` and `peak_rss_mib`, each with its `median` and every
  `samples` value, times to the microsecond, and `counters`: what `SHEN_JIT_STATS=1`
  reported on one more run, as far as the release reports it (`collections`,
  `peak_heap_kb`, `native_code_kb` and `code_objects`).
- In the newest release a run adds: `again`, the second run of the release it names, `of`,
  for the run's noise, its workloads as above. In an append run's newest release also:
  `beside`, the run's results for its references, each with its `release` and
  `workloads`, and `check`: for each workload, how far the second reference's times were
  from their record after scaling, and how far each reference's smallest memory sample
  was from its record's, as fractions. Memory is not scaled.
