"""Ordered prefix replacement and deletion, including in-place use."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from support import NATIVE, NEW, host, launch

DECODE = """(define decode {(slice u8) --> (slice u8)}
  [] -> []
  [(hex "5C") 110 | T] -> [(hex "0A") | (decode T)]
  [92 10 | T] -> (decode T)
  [92 | T] -> [47 | (decode T)]
  [13 | T] -> (decode T)
  [X | T] -> [X | (decode T)])
"""


def run():
    system = NATIVE.split("-")[0]
    linux = system == "linux"
    driver = ("compile.shen", NATIVE) if linux else ("macos.shen",)
    signature = "{i32 --> usize --> i32} N _" if linux else "{i32 --> i32} N"
    header = f"({system} files)\n"
    main = f"""
(define show {{(result.t (i32 * (span u8))) --> i32}}
  (:ok B) -> ({system}.write-all 1 (read-only B))
  (:err E) -> E)

(define main {signature}
  -> (let B (stack-bytes 9 [13 92 110 92 10 0 255 65 92])
          Out (stack-bytes 9)
          Short (stack-bytes 5 [1 2 3 4 5])
       (cases (= N 1) (show (into B (decode B)))
              (= N 2) (show (into Out (decode B)))
              (= N 3) (show (into Out (decode (bytes ""))))
              (= N 4) (show (into Out (decode (bytes "c#13;c#13;"))))
              true (let Status (show (into Short (decode B)))
                        _ ({system}.write-all 1 (read-only Short))
                     Status))))
"""
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        source, image = root / "decode.shen", root / "image"
        source.write_text(header + DECODE + main)
        host(NEW, *driver, source, image)
        exe = launch(root, "decode", image.read_bytes())
        expected = bytes([10, 0, 255, 65, 47])
        for i, output in enumerate([expected, expected, b"", b"", bytes(range(1, 6))]):
            r = subprocess.run([exe] + ["x"] * i, capture_output=True, timeout=10)
            assert (r.returncode, r.stdout, r.stderr) == (int(i == 4), output, b""), (i, r)

        for bad in ("[10 10 | (decode T)]", "(decode Other)", "[256 | (decode T)]"):
            source.write_text(header + DECODE.replace('[(hex "0A") | (decode T)]', bad) + main)
            host(NEW, *driver, source, image, reject=b"one output byte")


if __name__ == "__main__":
    run()
