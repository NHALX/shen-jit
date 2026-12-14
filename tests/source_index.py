"""Exercise the Shen source index with the temporary native libraries."""
import json
from pathlib import Path
import subprocess
import sys

shen = Path(sys.argv[1]).resolve()
module = Path("tools/source-index.shenmod").resolve().as_posix()
work = Path(sys.argv[2])


def index(*files, success=True):
    result = subprocess.run([shen, "script", module, *files], cwd=work, capture_output=True)
    assert (result.returncode == 0) == success, result
    return result


# Keep a definition-shaped list in data, a repeated name and UTF-8 before
# the opening parenthesis. Loading the source would trigger the error.
source = r'''(error "do not evaluate")
(package p []
  (shen.x.namespace n
    (export f)
    (set template (define fake X -> X))
    \* café *\ (define f {number --> number}
      6 -> 1 \\ TCP
      17 -> 2)
    (defmacro m [m] -> [])))
(define f X -> X)
(defcc <g> X := X;)
(defprolog rel X <--;)
(datatype t)
'''.replace("\n", "\r\n").encode()
path = "two scopes.shen"
(work / path).write_bytes(source)
(work / "bar.shen").write_bytes(b"(define parse [| |RS] -> RS)")
rows = [json.loads(line) for line in index(path, "bar.shen").stdout.splitlines()]
assert [(r["kind"], r["name"]) for r in rows] == [
    ("define", "f"), ("defmacro", "m"), ("define", "f"), ("defcc", "<g>"),
    ("defprolog", "rel"), ("datatype", "t"), ("define", "parse")]
f = rows[0]
assert f["scope"] == [{"kind": "package", "name": "p"}, {"kind": "namespace", "name": "n"}]
assert f["file"] == path and f["signature"] == "{number --> number}"
assert rows[2]["scope"] == [] and rows[2]["signature"] is None
assert rows[-1]["file"] == "bar.shen"
assert source[f["start"]:f["end"]].endswith(b"17 -> 2)")
assert f["line"] == 6 and f["column"] == len("    \\* café *\\ ".encode()) + 1
assert [source[r["start"]:r["end"]] for r in f["rules"]] == [b"6 -> 1", b"17 -> 2"]
assert [(r["line"], r["column"]) for r in f["rules"]] == [(7, 7), (8, 7)]
for invalid in [b"(define bad X -> X", b"(define bad X -> X))"]:
    (work / "bad.shen").write_bytes(b"(define good -> 1)\n" + invalid)
    failure = index("bad.shen", success=False)
    assert not failure.stdout and b"bad.shen:2:" in failure.stderr, failure
assert b"missing.shen" in index("missing.shen", success=False).stderr
print("Shen source index checks passed")
