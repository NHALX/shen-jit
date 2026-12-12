#!/usr/bin/env python3
"""Build a compact client-side search index (search-index.js) for the rendered guide."""

import json
import os
import re
import sys
from pathlib import Path

from guide_headings import plain_title, slugify


def extract_terms(body: str) -> str:
    """Collect notable inline-code symbols and terms for search without bloating the index."""
    cleaned = re.sub(r"```.*?```", "", body, flags=re.S)
    codes = re.findall(r"`([^`]{2,48})`", cleaned)
    seen: list[str] = []
    seen_set: set[str] = set()
    for c in codes:
        # Take the first token of an s-expression like "(isolate.scope F)" -> "isolate.scope"
        tokens = c.strip().lstrip("(").split()
        if not tokens:
            continue
        token = tokens[0]
        token = token.strip("()[]{}.,;:'\"")
        if len(token) < 2 or len(token) > 40:
            continue
        low = token.lower()
        if low not in seen_set:
            seen_set.add(low)
            seen.append(token)
        if len(seen) >= 24:
            break
    return " ".join(seen)


def index_file(path: str) -> list[dict[str, str]]:
    source = Path(path)
    base = "app-" + source.parent.name if source.name == "README.md" else source.stem
    html = "index.html" if base == "guide" else f"{base}.html"
    with open(path, encoding="utf-8") as f:
        lines = f.readlines()

    page_title = base
    intro = ""
    sections: list[tuple[str, str, list[str]]] = []
    counts: dict[str, int] = {}
    in_code = False
    cur_title = ""
    cur_anchor = ""
    cur_lines: list[str] = []

    def flush() -> None:
        nonlocal intro
        if cur_title:
            sections.append((cur_title, cur_anchor, list(cur_lines)))
        else:
            intro = extract_terms("".join(cur_lines))

    for line in lines:
        if line.strip().startswith("```"):
            in_code = not in_code
            cur_lines.append(line)
            continue
        if in_code:
            cur_lines.append(line)
            continue
        m = re.match(r"^(#{1,4})\s+(.*)$", line)
        if m:
            level = len(m.group(1))
            raw = m.group(2)
            slug = slugify(raw)
            if slug in counts:
                counts[slug] += 1
                anchor = f"{slug}-{counts[slug]}"
            else:
                counts[slug] = 0
                anchor = slug
            title = plain_title(raw)
            if level == 1 and page_title == base:
                page_title = title
                cur_title = ""
                cur_anchor = ""
                cur_lines = []
                continue
            flush()
            cur_title = title
            cur_anchor = anchor
            cur_lines = []
        else:
            cur_lines.append(line)
    flush()

    entries: list[dict[str, str]] = [
        {"u": html, "p": page_title, "t": page_title, "k": (base + " " + intro).strip()}
    ]
    for title, anchor, body_lines in sections:
        terms = extract_terms("".join(body_lines))
        entry = {"u": f"{html}#{anchor}", "p": page_title, "t": title}
        if terms:
            entry["k"] = terms
        entries.append(entry)
    return entries


def check_rendered(directory: Path, entries: list[dict[str, str]]) -> None:
    """Check the generated index and sidebar against Pandoc's actual output."""
    pages = {entry["u"] for entry in entries if "#" not in entry["u"]}
    topics = {p for p in pages if p != "index.html" and not p.startswith("app-")}
    anchors = {}
    for page in sorted(pages):
        html = (directory / page).read_text(encoding="utf-8")
        anchors[page] = set(re.findall(r' id="([^"]+)"', html))
        nav = html.partition('<nav aria-label="Guide">')[2].partition("</nav>")[0]
        links = re.findall(r'href="([^"]+)"', nav)
        if len(links) != len(topics) or set(links) != topics:
            raise SystemExit(f"{page}: sidebar must list each guide topic once")
        active = "examples.html" if page.startswith("app-") else page
        if page != "index.html" and f'href="{active}" aria-current="page"' not in nav:
            raise SystemExit(f"{page}: missing current page in sidebar")
    for entry in entries:
        page, _, anchor = entry["u"].partition("#")
        if anchor and anchor not in anchors[page]:
            raise SystemExit(f"missing search target {entry['u']}")


def main(argv: list[str]) -> int:
    check = argv[1:2] == ["--check"]
    if check:
        argv = argv[1:]
    if len(argv) < 3:
        print("usage: guide-index.py [--check] OUTPUT docs/guide.md [docs/PAGE.md ...]", file=sys.stderr)
        return 2
    out_path = argv[1]
    entries: list[dict[str, str]] = []
    for path in argv[2:]:
        entries.extend(index_file(path))
    if check:
        check_rendered(Path(out_path).parent, entries)
    os.makedirs(os.path.dirname(os.path.abspath(out_path)), exist_ok=True)
    with open(out_path, "w", encoding="utf-8") as f:
        f.write("window.SHEN_JIT_SEARCH=")
        json.dump(entries, f, separators=(",", ":"), ensure_ascii=False)
        f.write(";\n")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
