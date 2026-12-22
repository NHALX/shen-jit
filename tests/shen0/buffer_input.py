"""Check bounded reads through the handle, an alias and the sealed view."""
import os
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from support import NATIVE, NEW, host, launch

CHECK = """
(define check {(arena u8) --> i32}
  A ->
    (let H (buffer.new A)
         Alias H
         Other (buffer.new A)
      (if (and (= (buffer.read A 0 0 1) 114)
               (= (buffer.read A H 0 131073) 114)
               (= (arena.used A) 104)
               (= (buffer.read A Other -1 0) 111)
               (= (buffer.push A Other 42) 0)
               (= (buffer.read A Other 0 1) 114))
          (let Status (buffer.read A H 0 LIMIT)
               B (buffer.sealed A Alias)
            (if (= Status 0)
                (if (and (= (arena.length A H) (length B))
                         (= (buffer.read A Alias 0 0) 114)
                         (= (buffer.clear A Alias) -1)
                         (= (arena.get A Other 0) 42))
                    (SYSTEM.write-prefix B (i32.truncate-usize (length B)))
                    94)
                (if (and (= (length B) 0) (= (arena.length A H) 0)
                         (= (arena.get A Alias 0) -1)
                         (= (buffer.push A Alias 42) 0)
                         (= (arena.get A H 0) 42))
                    Status 95)))
          96)))
"""


SEAL = """
(define check {(arena u8) --> i32}
  A ->
    (let H (arena.alloc A 24)
         Alias H
         Full (arena.alloc A 20)
         Empty (arena.alloc A 1)
         B (buffer.new A)
         Used (arena.used A)
      (if (and (= (arena.seal A 0 0) -1)
               (= (arena.seal A B 0) -1)
               (= (arena.seal A H 25) -1)
               (= (arena.seal A H (usize.of-halves 4294967295 4294967295)) -1)
               (= (arena.length A H) 24)
               (= (arena.put-le32 A H 0 42) 0)
               (= (arena.seal A Full 20) 0)
               (= (arena.seal A Alias 3) 0)
               (= (arena.seal A Empty 0) 0))
          (let View (buffer.sealed A H)
            (if (and (= (arena.used A) Used)
                     (= (arena.length A Alias) 3)
                     (= (length View) 3)
                     (= (length (buffer.sealed A Empty)) 0)
                     (= (arena.put A Empty 0 1) -1)
                     (= (arena.put A Alias 0 1) -1)
                     (= (arena.put-le32 A Full 0 1) -1)
                     (= (arena.put-le32x5 A Full 0 1 2 3 4 5) -1)
                     (= (read-le32 (buffer.sealed A Full) 0) 0)
                     (= (buffer.push A H 1) -1)
                     (= (buffer.clear A Alias) -1)
                     (= (arena.seal A H 0) -1)
                     (= (arena.get A H 3) -1)
                     (= (read-le16 View 0) 42))
                42 2))
          1)))
"""


def run():
    system = NATIVE.split("-")[0]
    mac = system == "macos"
    args = ("macos.shen", "--smt") if mac else ("compile.shen", "--smt", "--prune", NATIVE)
    signature = "{i32 --> i32} N" if mac else "{i32 --> usize --> i32} N _"
    main = f"(define main {signature} -> (arena.with (usize.of 131192) (fn check)))"
    data = bytes(range(256)) * 257
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        src, dest = root / "check.shen", root / "image"
        src.write_text(f"({system} arena-seal)\n{SEAL}\n{main}")
        host(NEW, *args, src, dest)
        sealed = launch(root, "sealed", dest.read_bytes())
        result = subprocess.run([sealed], capture_output=True, timeout=10)
        assert (result.returncode, result.stdout, result.stderr) == (42, b"", b""), result

        for limit in (0, 65537):
            body = CHECK.replace("SYSTEM", system).replace("LIMIT", str(limit))
            src.write_text(f"({system} buffer-in stream)\n{body}\n{main}")
            host(NEW, *args, src, dest)
            exe = launch(root, f"read-{limit}", dest.read_bytes())
            for n in sorted({0, max(0, limit - 1), limit, limit + 1}):
                result = subprocess.run([exe], input=data[:n], capture_output=True, timeout=10)
                want = (0, data[:n]) if n <= limit else (101, b"")
                assert (result.returncode, result.stdout) == want and not result.stderr, (n, result)

            if limit:
                partial_error(exe)


def partial_error(exe):
    # Keep the writer open. After a short read the next read gets EAGAIN.
    reader, writer = os.pipe()
    try:
        os.set_blocking(reader, False)
        os.write(writer, b"prefix")
        result = subprocess.run([exe], stdin=reader, capture_output=True, timeout=10)
        assert (result.returncode, result.stdout, result.stderr) == (111, b"", b""), result
    finally:
        os.close(reader)
        os.close(writer)
