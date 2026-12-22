"""Run from the root. Check the new runtime directly against value.h and ops.h."""
from pathlib import Path
import re
import runpy
import subprocess
import sys
from tempfile import TemporaryDirectory

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from support import NATIVE, NEW, host, launch

runtime = Path("src/runtime")
base = Path("tests/shen0/runtime")


def inventory():
    # Extract names only. Ask the C compiler for the actual enum values.
    ops = Path("legacy/runtime/ops.h").read_text()
    prim = ops.split("enum Prim {")[1].split("};")[0]
    value = Path("legacy/runtime/value.h").read_text().split("/* Stream flags.")[0]
    names = re.findall(r"X\((OP_\w+),", ops) + ["OP_COUNT"]
    names += re.findall(r"\b(?:P|PRIM)_\w+", re.sub(r"/\*.*?\*/", "", prim, flags=re.S))
    names += re.findall(r"\b(?:TAG|T|V|SYM|FLOAT|PROC|CLO|FOREIGN|CODE|EXC|STREAM|POINTER)_[A-Z_]+\b", value)
    return list(dict.fromkeys(names + ["PVAR_TAG", "SHARED_BIT"]))


def shen_name(name):
    if name == "PVAR_TAG":
        return "#value.vm-pvar-tag"
    if name == "SHARED_BIT":
        return "#value.vm-shared"
    prefix, field = name.split("_", 1)
    family = {"P": "prim", "T": "type", "V": "vm"}.get(prefix, prefix.lower())
    return ("#inventory." if family in ("prim", "op") else "#value.") + family + "." + field.lower().replace("_", "-")


with TemporaryDirectory() as tmp:
    root = Path(tmp)
    names = inventory()
    c = root / "inventory.c"
    c.write_text('#include "legacy/runtime/ops.h"\nint main(void) {\n' +
                 "".join(f'printf("%u\\n", (unsigned){n});\n' for n in names) + '}\n')
    for src in (c, Path("legacy/tests/values.c")):
        subprocess.run(["cc", "-I.", str(src), "-o", root / src.stem], check=True, timeout=30)
    numbers = subprocess.check_output([root / "inventory"], timeout=10).splitlines()
    assert len(names) == len(numbers)
    checks = " ".join(f"(= (type {shen_name(n)} i32) {int(k)})" for n, k in zip(names, numbers))
    data = subprocess.check_output([root / "values"], timeout=10)
    assert data and len(data) % 88 == 0
    mac = NATIVE.startswith("macos")
    entry = "(macos buffer-in layout vm-memory)\n(define main {i32 --> i32} _" if mac else (
            "(linux buffer-in layout vm-memory)\n(define main {i32 --> usize --> i32} _ _")
    source = root / "check.shen"
    source.write_text(entry + f" -> (if (and {checks}) (arena.with (usize.of 32768) (fn check.values)) 2))\n"
                      + runpy.run_path(str(base / "fixture.py"))["modules"](["value", "inventory"])
                      + (base / "values.shen0").read_text())
    out = root / "unsigned"
    args = ("macos.shen",) if mac else ("compile.shen", NATIVE)
    host(NEW, args[0], "--unsafe", *args[1:], source, out)
    exe = launch(root, "check", out.read_bytes())
    subprocess.run([exe], input=data, check=True, timeout=10)
    print(NATIVE, len(names), "constants and", len(data) // 88, "value rows matched")
