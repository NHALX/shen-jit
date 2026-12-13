"""Semantic differential plus a small standalone repository for checks."""
import json
import os
from html.parser import HTMLParser
from itertools import zip_longest
from pathlib import Path
import shutil
import subprocess
import tempfile


class Events(HTMLParser):
    def __init__(self, path):
        super().__init__()
        self.events = []
        self.verbatim = False
        self.feed(path.read_text(encoding="utf-8"))
        self.close()

    def handle_starttag(self, tag, attrs):
        if tag in ("pre", "code", "script", "style"):
            self.verbatim = True
        self.events.append((tag, sorted(attrs)))

    def handle_endtag(self, tag):
        if tag in ("pre", "code", "script", "style"):
            self.verbatim = False
        self.events.append("/" + tag)

    def handle_data(self, data):
        if not self.verbatim:
            data = " ".join(data.split())
        if data:
            self.events.append(data)


def index(directory):
    script = (directory / "search-index.js").read_text(encoding="utf-8")
    prefix = "window.SHEN_JIT_SEARCH="
    assert script.startswith(prefix) and script.endswith(";\n")
    return json.loads(script[len(prefix):-2])


def compare(old, new):
    files = {p.relative_to(old) for p in old.rglob("*") if p.is_file()}
    assert files == {p.relative_to(new) for p in new.rglob("*") if p.is_file()}
    for path in sorted(files):
        if path.suffix == ".html":
            a, b = Events(old / path), Events(new / path)
            for i, (x, y) in enumerate(zip_longest(a.events, b.events)):
                if x != y:
                    raise AssertionError(f"{path} event {i}: {x!r} != {y!r}")
        elif path.suffix != ".js":
            assert (old / path).read_bytes() == (new / path).read_bytes(), path
    entries = index(new)
    assert index(old) == entries, "search index differs"
    # Both generators could agree on the same host-dependent wildcard order.
    pages = [entry["u"] for entry in entries if "#" not in entry["u"]]
    topics = sorted(p for p in pages if p != "index.html" and not p.startswith("app-"))
    apps = sorted(p for p in pages if p.startswith("app-"))
    assert pages == ["index.html", *topics, *apps], "unstable search page order"
    print(f"{len(list(old.glob('*.html')))} pages and {len(entries)} entries match")


CATALOG = """# Guide

## Group

- [Topic](topic.md)
  <a id="a--b-1" class="section-link"></a>
"""
TOPIC = r"""# Example

## A & B

1. **Outer** [self](#a--b-1)
   - *inner* [web](https://example.org/?a=1&b=2)

## A & B

| Signature | Notes |
| --- | --- |
| `A --> B` | `[H \| T]` |

| "Type" | A | B |
| --- | --- | --- |
| foo | 1 | 2 |

| Kind | A | B |
| --- | --: | --: |
| foo | 1 | 2 |

```shen
(x) \\ <unsafe>
```

```sh
echo "#" # note
```

```repl
(12+) <x>
&
```
"""


def examples():
    # Exercise the same delimiters as syntax, escaped text and code. One
    # section per example lets failures name the source without N processes.
    atoms = ("plain", "café & tea", "`x --> y`", "` * `", "`**`", "`]`",
             "`[x]`", "`  padded  `", "`   `", r"\*star\*", r"\[x\]",
             r"\#\!\<\>", r"left \| right", "`a < b & c`")
    for atom in atoms:
        for fmt in ("{}", "*see {} here*", "**see {} here**",
                    "[see {} here](https://example.org/?a=1&b=2)"):
            text = fmt.format(atom)
            yield f"Before {text} after."
            yield f"- outer\n  - {text}\n- next"
            yield f"1. {text}\n2. next"
            yield f"| Key | Value |\n| --- | --- |\n| `key` | {text} |"
    for language in ("shen", "sh", "repl", "text"):
        for body in ("# Heading\n- item", "(1+) <x>\n\n&", r'echo "#" # ok', r"x \\ note"):
            block = f"```{language}\n{body}\n```"
            yield block
            yield "- first\n  " + block.replace("\n", "\n  ") + "\n- last"
    for stars in ("*", "**", "***"):
        yield f"{stars}before [link](https://example.org/a(b)*c) after{stars}"
        yield f"[{stars}inside{stars}](https://example.org/a(b(c)))"
    yield "```text\n<x>\n```   "
    yield "##   Trim this heading  ###"
    yield "## Repeat\n\n## Repeat"
    yield "A * b * c and *end*"
    yield "**before *inner* after** and *before **inner** after*"
    yield "**bold *inside*** and *normal **inside***"
    yield "first\n  \nsecond"
    yield "- first\n \n- second"
    yield "- ```sh\n  before\n\n  after\n  ```\n- second"
    yield "- one\n\n  two\n- three"
    yield "A [label with \\] inside](https://example.org) and *a \\* b*."
    yield "Unmatched ` and [bracket, then [real](#a--b-1)."


def differential(root, run):
    cases = list(examples())
    source = TOPIC + "".join(f"\n### Case {i}\n\n{case}\n" for i, case in enumerate(cases))
    run(source)
    pandoc = Path(shutil.which(os.environ.get("PANDOC", "pandoc"))).resolve()
    subprocess.run([pandoc, "-f", "gfm", "-t", "html", "--standalone", "--toc",
                    "--toc-depth=2", "--section-divs", "--wrap=none",
                    "--template=site/template.html", "--lua-filter=site/guide.lua",
                    "-M", "doc", "-M", "page=topic", "-o", "oracle.html", "docs/topic.md"],
                   cwd=root, check=True, timeout=20)
    old = Events(root / "oracle.html").events
    new = Events(root / "build/guide-native/topic.html").events
    case = None
    for a, b in zip_longest(old, new):
        if isinstance(a, str) and a.startswith("Case "):
            case = cases[int(a.split()[1])]
        if a != b:
            raise AssertionError(f"{case!r}: Pandoc {a!r}, Shen {b!r}")
    print(f"{len(cases)} generated Markdown examples match Pandoc")


def fixtures(root):
    for directory in ("docs", "lib", "build/guide-native"):
        (root / directory).mkdir(parents=True)
    shutil.copytree("site", root / "site")
    for path in Path("build").glob("shen-fs.*"):
        if path.is_file():
            shutil.copy(path, root / "build")
    tool = Path("build/guide-tool" + (".exe" if os.name == "nt" else "")).resolve()
    (root / "docs/development-log.md").write_text("# History\n")

    (root / "README.md").write_text("# Project\n")

    def run(topic=TOPIC, catalog=CATALOG, error=None):
        (root / "docs/guide.md").write_text(catalog, encoding="utf-8")
        (root / "docs/topic.md").write_text(topic, encoding="utf-8")
        p = subprocess.run([tool, "docs/guide.md", "docs/topic.md", "--check",
                            "docs/development-log.md", "README.md"], cwd=root, timeout=10,
                           encoding="utf-8", stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        if error is None:
            assert p.returncode == 0, p.stdout
        else:
            assert p.returncode and error in p.stdout, (error, p.stdout)

    run()
    out = root / "build/guide-native"
    html = (out / "topic.html").read_text(encoding="utf-8")
    for marker in ('id="a--b-1"', '<strong>Outer</strong>', '<ul><li><em>inner</em>',
                   '?a=1&amp;b=2', 'class="reference"', 'class="arrow">--&gt;',
                   '<code>[H | T]</code>', 'data-label="&quot;Type&quot;"',
                   '<table><thead>', 'style="text-align: right;"', 'class="c"># note',
                   'class="c">\\\\ &lt;unsafe&gt;', 'class="p">(12+)', 'class="o">&amp;'):
        assert marker in html, marker
    assert index(out)[-1]["u"] == "topic.html#a--b-1"
    # A checked source can supply a fragment without having an HTML page.
    run(TOPIC + "\n[Home](../README.md#project)\n")
    assert 'href="https://github.com/tizoc/shen-jit/blob/main/README.md#project"' in (
        out / "topic.html").read_text(encoding="utf-8")
    run(TOPIC + "\n[Home](../README.md#missing)\n", error="broken fragment")
    run(catalog=CATALOG.replace("topic.md", "unknown.md"), error="unknown topic")
    run(catalog="# Guide\n", error="unlisted topic")

    # Like the Python regex, a rejected one-byte span leaves its closing
    # backtick available to start the next match.
    run(TOPIC + "\n## Search\n\n`x` between `alpha` and `Beta`\n"
        "\n```text\n## Hidden\n`ignored`\n```\n")
    assert index(out)[-1]["k"] == "between and"
    differential(root, run)
    for fragment, reason in (
        ("[label](https://example.org/a(b)", "unterminated link"),
        ("[label](../../FILE)", "leaves repository"),
        ("[label](data:text/html,bad)", "unsupported URL"),
        ("[label](//example.org)", "empty path component"),
        ("[label]()", "empty URL"),
        ("![image](x.png)", "unsupported markup"),
        ("[id]: https://example.org", "unsupported block"),
        ("intro\n> quote", "unsupported block"),
        ("````text\nbody\n````", "unsupported fence"),
        ("``multiple``", "multiple backticks"),
        ("| A | B |\n| --- | --- |\n| one |", "wrong cell count"),
        ("| A | B |\n| --- |", "wrong alignment count"),
        ("| A |\n| :---: |", "unsupported alignment"),
    ):
        run(TOPIC + "\n" + fragment + "\n", error=reason)
    run(TOPIC + "\n[x](javascript:bad)\n", error="unsupported URL")
    run(TOPIC + '\n[x](a"b)\n', error="unsafe URL")
    run(TOPIC + "\n[x](#example)\n", error="broken fragment")
    run(TOPIC + "\n[x](#missing)\n", error="broken fragment")
    run(TOPIC + "\n[x](missing.md)\n", error="missing")
    run(TOPIC + "\n```sh\n", error="unterminated fence")
    run(TOPIC + "\n> quote\n", error="unsupported block")
    run(TOPIC + "\nsee overrides.md\n", error="private document")
    run(catalog=CATALOG.replace("a--b-1", "unknown"), error="no bookmark")
    run(catalog=CATALOG + "- [Again](topic.md)\n", error="duplicate")
    (root / "lib/new.shenmod").write_text("(shen.module (name undocumented))")
    run(error="undocumented module")
    print("guide fixtures passed")


compare(Path("build/guide"), Path("build/guide-native"))
with tempfile.TemporaryDirectory(dir="build") as tmp:
    fixtures(Path(tmp))
