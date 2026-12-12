"""Smoke-test a binary archive in isolation, including the offline examples."""

import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path


def check_links(root):
    guide = root / "guide"
    pages = {p: p.read_text(encoding="utf-8") for p in guide.glob("*.html")}
    anchors = {p: set(re.findall(r' id="([^"]+)"', text)) for p, text in pages.items()}

    def check(source, link):
        if link.startswith(("https:", "http:", "mailto:")):
            return
        name, _, fragment = link.partition("#")
        target = (source.parent / name).resolve() if name else source
        if not target.exists() or (fragment and target in pages and fragment not in anchors[target]):
            raise SystemExit(f"{source.name}: broken link {link}")

    for page, text in pages.items():
        for link in re.findall(r' (?:href|src)="([^"]+)"', text):
            check(page, link)
    for example in Path("example-apps").glob("*/README.md"):
        readme = root / example
        if f'href="app-{example.parent.name}.html"' not in pages[guide / "examples.html"]:
            raise SystemExit(f"missing offline example: {example}")
        for link in re.findall(r'\]\(([^)]+)\)', readme.read_text(encoding="utf-8")):
            check(readme, link)


def run(root, name, *args):
    exe = name + ".exe" if sys.platform == "win32" else name
    return subprocess.check_output([str(root / exe), *args], cwd=root, text=True, timeout=60)


with tempfile.TemporaryDirectory() as directory:
    shutil.unpack_archive(sys.argv[1], directory)
    root, = (p for p in Path(directory).resolve().iterdir() if p.is_dir())
    check_links(root)
    for exe in ("shen-jit", "shen-jit-stlib"):
        if run(root, exe, "eval", "-e", "(+ 20 22)").strip() != "42":
            raise SystemExit(f"{exe} failed evaluation")
    run(root, "shen-jit", "build", "example-apps/depends/depends.shenmod", "-o", "depends")
    fixture = "example-apps/depends/fixture/"
    output = run(root, "depends", "--why", "main", "b.stop",
                 fixture + "a.shen", fixture + "b.shen", fixture + "c.kl")
    if "main calls run" not in output or "run calls b.stop" not in output:
        raise SystemExit(output)
    print("Packaged executables, guide links and dependency example passed")
