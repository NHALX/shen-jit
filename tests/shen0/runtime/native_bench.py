"""Time 256 MiB of SIMD reads from strings, shared bytes and external memory."""
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory

PROGRAM = """
(define double-text
  0 X -> X
  N X -> (double-text (- N 1) (cn X X)))

(define probe
  F X N -> (let Start (get-time unix)
                Total (F X N)
                Seconds (- (get-time unix) Start)
             (if (= Total (* N (* 65536 65535)))
                 (output "READ ~A~%" Seconds)
                 (simple-error "SIMD checksum"))))

(let F (shen-jit.install
        [code checksum 2 5 [0 16 1048576 1]
          [[word-number 0 [const 0]]
           [word-number 1 3]
           [loop 0]
           [word-number 2 [const 0]]
           [loop 1]
           [vec-load 0 2 2]
           [vec-mask 3 0]
           [word+ 0 0 3]
           [word+ 2 2 [const 1]]
           [word-unless< 2 [const 2] 2]
           [again 1]
           [label 2]
           [word- 1 1 [const 3]]
           [word-unless> 1 [const 0] 3]
           [again 0]
           [label 3]
           [word-box 4 0]
           [return 4]] []])
     X (double-text 20 (n->string 200))
     Y (isolate.share (shen-jit.string->bytes X))
"""

static = bool(os.environ.get("STATIC"))
columns = ["string", "shared bytes"]
modules = []
if static:
    PROGRAM += """
  (do (probe F X 1) (probe F Y 1)
      (probe F X 256) (probe F Y 256)))
"""
else:
    columns.append("pointer")
    modules = ["-m", "memory"]
    PROGRAM += """
     P (memory.alloc 1048576)
     _ (shen-jit.copy-bytes P 0 Y 0 1048576)
  (do (probe F X 1) (probe F Y 1) (probe F P 1)
      (probe F X 256) (probe F Y 256) (probe F P 256)
      (memory.free P)))
"""

reference = "build/legacy/c-shen-jit"
if static:
    elf = runpy.run_path(str(Path(__file__).with_name("static_linux.py")))["elf"]
    elf(reference)
    elf("build/shen-jit")
times = {"C": [], "Shen/0": []}
with TemporaryDirectory() as directory:
    path = Path(directory) / "native-read.shen"
    path.write_text(PROGRAM)
    for i in range(5):
        for label in list(times)[::1 if i % 2 == 0 else -1]:
            exe = reference if label == "C" else "build/shen-jit"
            output = subprocess.check_output([exe, "eval", *modules, "-l", path], timeout=60, text=True,
                                             env=dict(os.environ, SHEN_JIT_MAX_HEAP="1G"))
            rows = [1000 * float(r.split()[1]) for r in output.splitlines() if r.startswith("READ ")]
            assert len(rows) == 2 * len(columns), output
            times[label].append(rows[len(columns):])
            print(i + 1, label, *times[label][-1])
for column, name in enumerate(columns):
    c, native = [sorted(r[column] for r in rows)[2] for rows in times.values()]
    print(f"{name}: C {c:.3f} ms, Shen/0 {native:.3f} ms, {native / c:.3f}x")
