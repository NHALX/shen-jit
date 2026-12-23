"""Check private collector invariants including poisoning and wrapped symbol probes."""
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

import fixture

signature = "{i32 --> i32} _" if fixture.MAC else "{i32 --> usize --> i32} _ _"
modules = fixture.modules(("value", "storage", "symbols", "heap"))
source = f"""({fixture.SYSTEM} arena region ffi layout vm-memory)
(define main {signature} -> (storage.with 196608))
""" + modules + Path(__file__).with_suffix(".shen0").read_text()
with TemporaryDirectory() as tmp:
    exe = Path(tmp) / "heap"
    fixture.compile_guest(exe, source, True)
    subprocess.run([exe], check=True, timeout=10)
