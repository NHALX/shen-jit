# Example applications

Start with the README for the task you want to try. Each application is in `example-apps/` in
both the checkout and the release archives. Run its commands from the root unless it says otherwise.

| Task | Example | What you need |
| --- | --- | --- |
| Trace calls, find dead code or explain a path in Shen or KL | [`depends`](../example-apps/depends/README.md) | The included fixture works on static builds too. Writing TSV files needs a dynamic build. |
| Extract definitions and calls from C into NDJSON | [`source-facts`](../example-apps/source-facts/README.md) | [Tree-sitter](tree-sitter.md#build-and-load), the C grammar and the filesystem adapter. Configured builds also use the process adapter. |
| Find callers or callees in that NDJSON, singly or in batches | [`source-deps`](../example-apps/source-deps/README.md) | The filesystem adapter. The analyser can use an export from another machine. |
| Serve counters over HTTP, accept JSON and stream NDJSON | [`sqlite-http`](../example-apps/sqlite-http/README.md) | [SQLite](sqlite.md) and a database file. |
| Inspect and edit a local Git repository | [`shen-git`](../example-apps/shen-git/README.md) | macOS or Linux, a C compiler and zlib headers for the [Git library](git.md). |
| Delay or drop traffic, record HTTP responses and replay them | [`fault-proxy`](../example-apps/fault-proxy/README.md) | A dynamic build. The proxy handles UDP, TCP and HTTP/1.1. |

To embed the SQLite service, [call `counter-app.run` or supply a custom handler](../example-apps/sqlite-http/README.md#files-and-tests).

For smaller examples, a checkout or source tarball includes the full `tools/` directory.
Binary archives include the [file copy](fs.md#example-and-validation), [process filter](processes.md#file-filter-application)
and [HTTP client](curl.md#downloader-and-tests) examples. For the tools that analyse Shen/JIT itself, see
[Reviewing changes](changes.md).

## Trace a call in Shen

From a binary archive, run the following commands at its root. In a checkout or source
tarball, replace `./shen-jit` with `build/shen-jit`. This traces the calls from `main`
to `b.stop` in the three sample files without running them.

```sh
./shen-jit build example-apps/depends/depends.shenmod -o depends
sample=example-apps/depends/fixture
./depends --why main b.stop "$sample/a.shen" "$sample/b.shen" "$sample/c.kl"
```

```text
main reaches b.stop, as
  main calls run
  run reaches b.stop, as
    run calls b.stop
```

Replace `--why main b.stop` with `--reach run` for the list of possible callees, or
`--root main` to find functions the program cannot reach from its entry point.

## Trace a call in C

First [extract a directory](../example-apps/source-facts/README.md#extract-a-directory).
The extractor writes one JSON object per line. Keep that file to run multiple queries
without parsing the C sources again.

Next, [run a report](../example-apps/source-deps/README.md#run-a-report) and check how
many files had syntax errors. To follow a call forward use `--reach`. To work backwards
from a changed function use `--impact`. The [query examples](../example-apps/source-deps/README.md#questions-and-matching)
show both directions on the same runtime code.
