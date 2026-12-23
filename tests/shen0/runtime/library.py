"""Reject bad manifests before a terminal save can publish a program."""
from pathlib import Path
import subprocess
import sys
import tempfile

cases = [
    ('', 'no exports'),
    ('("dynamic" demo.dynamic (fixnum) fixnum)', 'requires eval'),
    ('("bad-name" demo.plus (fixnum fixnum) fixnum)', 'invalid library export'),
    ('("wrong" demo.plus (fixnum) fixnum)', 'arity'),
    ('("open" demo.symbol () fixnum)', 'invalid library export'),
    ('("close" demo.symbol () fixnum)', 'invalid library export'),
    ('("2x" demo.symbol () fixnum)', 'invalid library export'),
    ('("_x" demo.symbol () fixnum)', 'invalid library export'),
    ('("type" demo.next (string) fixnum)', 'invalid library export'),
    ('("missing" demo.missing () fixnum)', 'demo.missing'),
    ('("dup" demo.symbol () fixnum)\n' * 2, 'duplicate library export'),
]
with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    manifest = root / "exports"
    for source, message in cases:
        manifest.write_text(source)
        p = subprocess.run([sys.argv[1], "script", "tools/shen0/save-library.shen", "example",
                            "tests/shen0/runtime/library.shen", manifest, root / "program",
                            root / "header", root / "wrappers"], text=True,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        assert p.returncode and message in p.stdout, p.stdout
        assert not (root / "program").exists()
    for name in ("2x", "_x"):
        p = subprocess.run([sys.argv[1], "script", "tools/shen0/save-library.shen", name,
                            "tests/shen0/runtime/library.shen", manifest, root / "program",
                            root / "header", root / "wrappers"], text=True,
                           stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=30)
        assert p.returncode and "invalid library name" in p.stdout, p.stdout
print("closed library: invalid manifest checks passed")
