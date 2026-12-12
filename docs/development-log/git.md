# Local Git operations

[Development log](../development-log.md) · [Terms and machines](../development-log.md#terms-used-throughout)

- **The library** (2026-11-21, Apple M3 Max). The optional `git` module implements in Shen repository discovery,
  loose and packed objects with offset and reference deltas, the index, versions 2 to 4, refs under `.lock`
  files, Git's config syntax, ignore rules, status, staging, switching with rollback, three-way merges of
  distinct paths, Myers diffs in linear space with Git's hunks, clone and repack. Its adapter is SHA-1 and
  SHA-256 written from FIPS 180-4, zlib, CRC32 and an `lstat` that fills the index's stat fields; it needed
  OpenSSL for the digests before. New files come from `fs.write-new`, a temporary file made with Git's mode
  and renamed without replacement, so they have Git's permissions under any umask. The API is typed, and a
  switch, merge, commit or ref update gives an outcome rather than a raised string. The `shen-git` example is
  a typed program over it. `make test-shen-git` checks a typed client, and the example's repositories,
  patches, packs and modes in both hash formats against Git 2.50.
- **Stat data, packs and delta bases** (2026-11-21, Apple M3 Max, against the first version of the library).
  Status, diff, add and switch read a file again only when its stat data changed or is as recent as the
  index, as Git does; before, they hashed every tracked file, and Git saw every staged file as modified until
  it refreshed its index. Packs stay open on the repository handle, checked by their trailer, where moving
  between two packs read the other one again and hashed it whole, up to 512 MiB. Delta bases are kept by
  offset, up to 16 MiB: reading the 50 versions of a 200 KB file packed with `--depth=50`, chains up to 32
  long, in one process took 32 ms without them and 5 ms with them.
- **Rejected or left out.** Delta compression in repack, which writes full objects: it would make packs
  smaller, but the search for deltas is most of what packing costs, and nothing local needed smaller packs.
  The code points that HFS+ ignores in names, which Git's `core.protectHFS` checks so that a name such as
  `.g` followed by a zero-width joiner and `it` cannot reach `.git` on macOS: the library refuses `.git` in any
  ASCII case and `git~1`, but not those spellings.
- **`export-tree!` through links** (2026-12-02, Apple M3 Max, from an outside review). It made a tree's
  directories with `fs.mkdirs`, which follows a link, so a link the tree itself makes took what goes below it
  out of `Dir`: a link `A` before a directory `a`, which Git's `fsck` accepts, on a disk that ignores case, as
  macOS's does, or a link and a directory of one name, which `fsck` refuses but reading a tree does not; and a
  link already in `Dir` did the same. On macOS such a tree wrote its file into the directory the link named. A
  directory is now made only where nothing is, and anything else there is an error, as a switch refuses a parent
  that is a link; trees are limited to 256 levels and a link's target is checked, as a switch does.
- **Myers' snakes take their box apart once a round** (2026-12-03, Apple M3 Max at load 2.6 to 3.2, against main
  cb1ea42e). `shen-git diff HEAD~200 HEAD` on this repository spent 83% in `snake-forward` and `snake-backward`,
  which matched the box `[L T R Bt Delta VF VB Off]` on each diagonal they tried and built it again to pass on. They
  take it apart once, and `snake-forward-at` and `snake-backward-at` loop over the diagonals with its eight parts as
  arguments: 593 to 610 → 518 to 522 ms, seven runs alternated, the same 67,967 lines of output.
- **The snakes' vectors read without `<-vector`'s tests** (2026-12-03, Apple M3 Max at load 4.5, against main
  19e50e4b). With the box taken apart, the two snake loops were still 80% of `shen-git diff HEAD~300 HEAD`. They read
  and write their vectors with `<-address` and `address->`, without the tests of index 0 and of an element never
  written, which their indices never meet. The search alone over 20,000 lines coded as numbers, one in 37 changed:
  11.4 to 12.5 → 9.5 to 10.0 ms. `shen-git diff HEAD~300 HEAD`, seven runs alternated: 967 to 985 → 846 to 859 ms,
  and 1,110 to 1,119 before the box, the same 126,289 lines of output.
  - **Rejected: the search as a typed module,** `git/myers`, `(typed)` and required by `git`, with the box's eight
    parts as arguments. Its loops ran in registers, but reading the vectors, with `<-vector`'s tests, cost there what
    it costs untyped, and the search alone took 9.4 to 9.6 ms where `numbers` loaded sealed with it, and 14.1 ms, 23%
    more than untyped, where `buffer` had loaded `numbers` unsealed before, as a typed module's calls into a module
    loaded unsealed are not inlined. Its first version tested Delta's parity with `fxremainder` in the loop, which the
    JIT sends to C, and made the whole diff slower, 961 to 983 → 1,026 to 1,043 ms.
- **Each box sheds its shared ends, and one with an empty side needs no search** (2026-12-03, Apple M3 Max at load
  3.5, against main 132910e1). The search tried every diagonal of each round, so a box with no width or no height,
  a file added or deleted whole, took time growing with its square: 1,000 lines 5.9 ms, 2,000 lines 22.5 ms, 4,647
  lines 121 ms. `HEAD~300..HEAD` adds or deletes 524 files, by that rate about 350 ms of the 850. As Git's `xdiff`
  does, `diff-path` now slides over the lines a box's two ends share, and gives a box left with an empty side as a
  run of insertions or deletions: such a file takes no time, and the search over 20,000 lines 9.5 to 10.0 → 9.2 ms.
  `shen-git diff HEAD~300 HEAD`, six runs alternated: 840 to 870 → 420 to 440 ms, the snake loops 80% → 66% of it.
  The output changes in 498 of 126,176 lines, which take another of the diffs of the same length, mostly over blank
  lines and repeated headings: it still changes 106,275 lines, as `git diff --minimal` does, and applied to
  `HEAD~300` it gives `HEAD`'s tree.
- **The search runs over the lines both sides have** (2026-12-03, Apple M3 Max at load 4 to 5, against main
  691c99f9). A line that one side has and the other lacks is changed in every diff of the two, and lengthens the
  search: over the 245 files of `HEAD~300..HEAD` changed on both sides, the sum of D² would fall to 1.3% without
  such lines, and the development log alone, D 6,014 → 561, took 240 of the diff's 430 ms. As Git's `xdiff` does,
  `line-blocks` marks which side has each line's code, searches the kept lines alone, and maps the blocks back,
  every other line changed between the matches: the log's search 239 → 2.7 ms, `src/runtime/jit.c`'s 22 → 1.3.
  `shen-git diff HEAD~300 HEAD`, seven runs alternated: 450 to 460 → 130 ms, the search gone from its profile,
  which reading objects and lines now leads. It is as minimal as before, as no line one side lacks can be in a
  common subsequence: 106,297 lines changed, as `git diff --minimal` changes, and applied to `HEAD~300` it gives
  `HEAD`'s tree. Another of the diffs of the same length shows in 2,212 lines of its 126,000.
- **Packs mapped, not read** (2026-12-03, Apple M3 Max at load 3.4 to 3.5, against main 6de5c002 with its `lib/`
  and runtime). A pack was read whole the first time one of its objects was needed, and every pack index read and
  its SHA-1 checked: of this repository's 32 packs, `status` and the diff of one commit read 12, 23 MB, `log` 17,
  26 MB, and each all 32 indexes, 744 KB. Both are now mapped by `mmap.read`, under a handle that unmaps them once
  nothing reaches them, so that only the pages an object lies in are read, and an index's own checksum is not
  checked, as Git does not when it reads one. The adapter reads mapped bytes through `shen_memory`, new in the C
  API. Ten runs of each command, three rounds alternated: the diff of one commit 36.1 to 36.8 → 27.6 to 28.2 ms,
  `status` 61.0 to 62.2 → 51.3 to 53.4, `log` 28.8 to 30.9 → 20.7 to 22.6, `ls-tree -r` 20.6 to 23.3 → 11.3 to
  13.2, the diff of 300 commits 124 to 127 → 115 to 116, `show` 8 to 10 both. In one process, the diff of one
  commit with a repository opened anew 22.6 → 18.3 ms, and 4.0 with its objects cached: the rest is inflating,
  applying deltas, and the check of each loose object's SHA-1, which a test asks for.
  - **Rejected: packs before loose files.** Each object read looks for a loose file first, by `lstat`: 1,661 of
    them in the diff of 300 commits, which the runtime's profiler put at a third of it; Git looks in its packs
    first. 130 → 126 ms for those 300 commits, and for one commit in one process 22.4 → 23.0: `SHEN_JIT_PROFILE`'s
    samples land where system calls return, and the `lstat`s cost little.
- **The device left out of stat data** (2026-12-03, Apple M3 Max at load 2.0 to 2.6, against main c9205a6a with
  its `lib/`). `unchanged-stat?` compared an entry's device with the file's, which Git does only when built with
  `USE_STDEV`, and it is not by default. This checkout's index recorded device 16777231 and its files gave 16777233,
  as macOS may number a volume anew when it starts, and Git never rewrites an entry whose stat data it finds
  unchanged: each `status` read and hashed 694 of the 855 tracked files, a third of its time in SHA-1. Now 5 are
  opened. Ten runs each, three rounds alternated: `status` 49.6 to 50.9 → 24.2 to 27.1 ms, `diff` of the worktree
  40.4 to 40.7 → 15.1 to 18.3, `diff --cached` 13 to 14 both.
- **Packs searched from their fanout tables** (2026-12-03, Apple M3 Max at load 2.0 to 2.2, against main 95a99e43
  with its `lib/`). Finding an ID in a pack's index searched all its IDs, comparing a byte at a time by `buffer.u8`
  on a slice made for each row tried, and an ID that is in none of this repository's first packs was searched for
  in each. The index's fanout table now bounds the search to the IDs that begin with the same byte, as in Git, and
  IDs compare four bytes at a time where they lie. `log` of 530 commits in one process 10.9 to 11.4 → 8.7 ms; ten
  runs of each command, three rounds alternated: `log` 20.3 to 21.4 → 18.2 to 19.0 ms, the diff of 300 commits 117
  to 120 → 110 to 111, the diff of one commit, `status`, `show` and `ls-tree` level.
  - **Rejected again: packs before loose files,** over the fanout search. `log` in one process 8.45 → 7.6 to 7.8 ms
    and the 300 commits 111 → 107, but `show HEAD~5`, whose objects are loose, 8.3 to 8.5 → 9.7 to 10.1: a read
    that finds its objects loose never opens the 32 indexes. Recent objects are loose until a repack.
- **A resolved path scanned for NUL once** (2026-12-03, Apple M3 Max at load 2.6 to 2.9 with a virtual machine
  taking 140% of a core, against main a016f61c with its `lib/`). `fs.resolve` checked a path with `fs.checked`, again
  in `io.file-path-at` and again once joined, each a copy by `shen-jit.string->bytes` and a scan by
  `io.file-no-nul`, 66 ns for 50 bytes; `io.file-no-nul` was 4.8% of `status` and 3.8% of `log` in one process. It
  now only sizes the path before and after `io.file-path-at`, which scans it and the home directory it joins:
  `fs.resolve` 360 → 200 ns, `fs.join` level; in one process, four rounds alternated, `status` 16.9 to 18.5 → 16.7
  to 17.3 ms and `log` 10.2 to 10.7 → 9.6 to 10.3. Scanning in C instead was the plan, and C already does it:
  `fs.c`'s `read_path` and the FFI's string arguments refuse a NUL. The scan stays in Shen as an absolute path
  resolves without reaching C, the pure checks of a static build have no adapter, and the error is raised, where
  `fs.c` returns it. A scan of the string where it lies, without the copy, would take a declaration typing a string
  as `buffer.storage`, for 15 ns of the 66.
- **`status`: each directory looked at once, kinds from the listing, fewer memos** (2026-12-03, Apple M3 Max at
  load 2.4 to 2.9, against main cf5273eb with its `lib/`). `status` made 3,254 `lstat` calls for 855 tracked files:
  1,288 were `parents-clear?` checking every directory above each file again, and 908 the scan for untracked files
  asking each name's kind. Three changes, each first timed in a copy of `lib/`:
  - A repository's new field `clear` holds a dictionary of the directories looked at while `status` or
    `worktree-changes` reads the worktree, and `[]` otherwise, as a write may change them; the check a patch makes
    of its file again comes after. In one process 14.3 → 12.4 ms.
  - Each ignore match made a dictionary to remember what `**` tried, and this repository's
    `**/.claude/settings.local.json` is tried on every path. A rule now has one only where its pattern has two or
    more runs of stars, as with one each position of the path is tried once from it. 12.4 → 11.5 ms with the first.
  - `fs.entries`, new, gives each name with its kind: `fs.c` keeps a byte of kind for each name from `d_type`, or
    Windows' attributes, 255 where the listing does not say, which Shen looks up by `lstat`. The adapter's ABI is
    2. The scan for untracked files reads kinds so.
  Three rounds alternated, in one process: with the first two 14.2 to 14.7 → 10.7 to 11.0 ms, with all three 13.7
  to 14.9 → 9.6 to 10.0 ms; 3,254 `lstat` calls → about 1,100, where Git makes about one for each tracked file.
  `shen-git` built from each, best of twenty runs, three rounds alternated, with 13 files changed: `status` 28.3 to
  29.3 → 23.7 to 24.0 ms, `diff` of the worktree 33.6 to 34.0 → 32.0 to 32.2, `log` level; Git's `status` 11.4.
  - **Rejected: comparing a pattern with no wildcard as bytes.** Making two strings to compare cost more than the
    match it skips: 14.3 → 14.9 ms.
  - Left: each native call of `fs` first asks the adapter its ABI by a foreign call.
- **Strings scanned where they are** (2026-12-05, Apple M3 Max, against main 806eca96 with its `lib/`). `split`,
  `partition-text`, `file-part?` and a commit message's check copied the string into a view to scan it, and
  `split` sliced the view again for each part; `bytes.find` and `bytes.span` read a string as they read bytes.
  `file-part?` tests for a NUL or a slash in one `span`, and lowercases a part to compare it with the names Git
  keeps only when it is five bytes or fewer, as they are. 50,000 index paths of four parts, best of nine, three
  rounds alternated: `split` 13.7 to 13.8 → 3.5 to 3.6 ms, `partition-text` 3.0 → 1.3, `checked-work-path`
  46.1 to 46.4 → 23.6 to 23.8 (25.4 to 25.5 lowercasing every part), and `read-index` of an index of those
  paths 72.8 to 73.3 → 50.6 to 53.7.
- **`ensure` makes its message only when it fails** (2026-12-05, Apple M3 Max, against main bc1b2834 with its
  `lib/`). Its 136 calls made their message first, most by `make-string`, among them `checked-name` for each part
  of each path and `unhex` for each object ID. A macro now writes a call as an `if`; the function stays for a
  caller that passes it. Best of nine, three rounds alternated: 50,000 IDs through `unhex` 5.32 to 5.42 → 3.97 to
  4.05 ms, `checked-work-path` over 50,000 paths 22.0 to 22.3 → 12.4 to 13.0, `read-index` of them 50.3 to 53.5 →
  42.1 to 45.1, and `committed-index` of their tree 78.8 to 80.3 → 68.4 to 68.6.
- **A committed tree's paths checked once** (2026-12-05, Apple M3 Max, against main 59d0cceb with its `lib/`).
  `committed-index`, under status, diff, switch, merge and restore, gave each path to `checked-work-path`, which
  split it and checked each part again, though reading each tree had checked every name; only the limit of
  4,096 bytes was new, and is all it tests now. The tree of 50,000 paths, best of nine, three rounds alternated:
  69.1 to 71.1 → 51.2 to 53.5 ms.
- **A committed tree's walk is in the index's order** (2026-12-05, Apple M3 Max, against main cca2d9c7 with its
  `lib/`). `committed-index` sorted the paths it walked, though reading a tree checks that its names are in Git's
  order, a directory's read as if it ended in a slash, and no name holds one: two paths then first differ where
  their names did, or one is a file whose name begins the other's directory, and comes first either way. The walk
  gathers them backwards, so a `reverse` replaces the sort. Its callers compare through dictionaries and sort what
  they write, so none relied on the order; it matched Git's index over the 50,000 paths and names such as `a-b`,
  `a.c`, `a/x-d` and `a/x.d/e`. The tree of 50,000 paths, best of nine, three rounds alternated: 50.5 to 52.2 →
  13.6 to 14.1 ms.
  - **Rejected: a native comparison of bytes in `bytes`,** `mismatch`, a `define-native` of 10 lines that compares
    16 bytes at a time, for git's `bytes<`, which datalog's `text<` and the change map's `bytes<` could share.
    Sorting the 50,000 index entries took 34.2 → 20.9 ms, and an index write of them, which reads it (39 ms),
    sorts and encodes it (24 ms), would gain a tenth. This repository's 897 entries sort in 0.24 against 0.18
    ms, of a command that takes several. The sort that cost most needed no comparisons at all.
- **The index sorted once when written** (2026-12-05, Apple M3 Max, against main 85dbfdc7 with its `lib/`).
  `finish-index!` sorted every index it wrote, though `restore` had sorted its own to check that no path lies
  under another, and `unstage` keeps the entries it does not remove in the order it read them, backwards. It
  writes the index as given now: `add` sorts, as its new entries come from a dictionary, `restore` sorts once and
  `unstage` reverses. One path unstaged and restored in the 50,000-entry index, each written to disk, nine times,
  three rounds alternated: `unstage!` 134.7 to 136.8 → 92.3 to 95.0 ms, `restore-staged!` 197.9 to 201.1 → 155.1
  to 157.9. Writing `unstage`'s entries backwards fails the Git suite, as Git refuses the index.
