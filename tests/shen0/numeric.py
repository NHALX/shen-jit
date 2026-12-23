"""Mixed numeric operations for the saved-bytecode interpreter."""
from pathlib import Path
import signal
from tempfile import TemporaryDirectory

from support import NATIVE, NEW, host, launch, run as execute

CHECK = """
(define correct? {i64 --> i64 --> boolean}
  X Y ->
    (let A (float.from-i64 X)
         B (float.from-i64 Y)
         Min (i64.of-halves 2147483648 0)
         Nan (usize.of-halves 2146959360 49)
      (and (= (i64.checked-quot X Y) -2) (= (i64.checked-rem X Y) -1)
           (= (i64.checked-quot Y X) 0) (= (i64.checked-rem Y X) 3)
           (= (i64.checked-quot X -1) 7) (= (i64.checked-rem X -1) 0)
           (= (i64.checked-quot Min 1) Min) (= (i64.checked-rem Min 3) -2)
           (= (usize.bits-float (float.bits-usize Nan)) Nan)
           (= (usize.bits-float (float.from-i64 Min)) (usize.of-halves 3286237184 0))
           (= (usize.bits-float (float.from-i64 9007199254740993)) (usize.of-halves 1128267776 0))
           (= (usize.bits-float (fl- B A)) (usize.of-halves 1076101120 0))
           (= (usize.bits-float (fl/ A B)) (usize.of-halves 3221400234 2863311531))
           (= (usize.bits-float (fl/ B (float.from-i64 0))) (usize.of-halves 2146435072 0)))))
"""


def run():
    system = NATIVE.split("-")[0]
    mac = system == "macos"
    driver = ("macos.shen",) if mac else ("compile.shen", "--prune", NATIVE)
    sig = "{i32 --> i32} _" if mac else "{i32 --> usize --> i32} _ _"
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        src, dest = root / "numeric.shen", root / "image"
        src.write_text(f"({system})\n{CHECK}\n(define main {sig} -> (if (correct? -7 3) 42 1))")
        host(NEW, *driver, src, dest)
        execute(launch(root, "check", dest.read_bytes()), 42)

        for expr in ("(float.from-i64 (usize.of 3))", "(usize.bits-float (i64.of 0))",
                     "(fl/ (float 1) (i64.of 1))", "(i64.checked-rem (usize.of 1) 2)"):
            src.write_text(f"({system})\n(define main {sig} -> (do {expr} 0))")
            host(NEW, *driver, src, dest, reject=b"type error")

        trap = signal.SIGFPE if NATIVE == "linux-x86-64" else signal.SIGTRAP
        for op in ("quot", "rem"):
            for i, operands in enumerate(("1 0", "(i64.of-halves 2147483648 0) -1")):
                src.write_text(f"({system})\n(define main {sig} -> (do (i64.checked-{op} {operands}) 0))")
                host(NEW, *driver, src, dest)
                execute(launch(root, f"{op}{i}", dest.read_bytes()), -trap)
