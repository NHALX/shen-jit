#!/usr/bin/env python3
"""Check documentation consistency: links, anchors, guide page registration and module coverage."""

import glob
import os
import re
import sys

from guide_headings import slugify
import perf_history

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_BLOB = "https://github.com/tizoc/shen-jit/blob/main/"
NON_RENDERED_DOCS = {"guide", "development-log", "overrides"}


def extract_anchors(path: str, rendered: bool = False) -> set[str]:
    """A rendered page's title, its first heading, reserves its slug but has no id there."""
    anchors: set[str] = set()
    counts: dict[str, int] = {}
    in_code = False
    first = True
    with open(path, encoding="utf-8") as f:
        for line in f:
            if line.strip().startswith("```"):
                in_code = not in_code
                continue
            if in_code:
                continue
            m = re.match(r"^(#+)\s+(.*)$", line)
            if m:
                slug = slugify(m.group(2))
                title = first and rendered and m.group(1) == "#"
                first = False
                if slug in counts:
                    counts[slug] += 1
                    anchors.add(f"{slug}-{counts[slug]}")
                else:
                    counts[slug] = 0
                    if not title:
                        anchors.add(slug)
            for aid in re.findall(r'id="([^"]+)"', line):
                anchors.add(aid)
    return anchors


def strip_fenced_code(text: str) -> str:
    return re.sub(r"```.*?```", "", text, flags=re.S)


def main() -> int:
    errors: list[str] = []

    # Each top-level page gets one entry in the guide's navigation.
    pages = {os.path.basename(p)[:-3] for p in glob.glob(os.path.join(ROOT, "docs", "*.md"))}
    pages -= NON_RENDERED_DOCS
    guide = os.path.join(ROOT, "docs", "guide.md")
    with open(guide, encoding="utf-8") as f:
        catalog = strip_fenced_code(f.read())
    # The illustrated guide is copied verbatim. Its local links name rendered pages.
    if "](architecture.html)" not in catalog:
        errors.append("docs/guide.md: missing architecture guide link")
    with open(os.path.join(ROOT, "docs", "architecture.html"), encoding="utf-8") as f:
        architecture = f.read()
    ids = set(re.findall(r' id="([^"]+)"', architecture))
    for target in re.findall(r' (?:href="#|data-copy=")([^"]+)"', architecture):
        if target not in ids:
            errors.append(f"docs/architecture.html: missing target #{target}")
    for page in re.findall(r' href="([\w-]+)\.html"', architecture):
        if page != "index" and page not in pages:
            errors.append(f"docs/architecture.html: unknown guide page {page}.html")
    listed = re.findall(r"^- \[[^\]]+\]\(([\w-]+)\.md\)", catalog, re.M)
    if len(listed) != len(set(listed)):
        errors.append("docs/guide.md: duplicate navigation entry")
    for page in sorted(pages - set(listed)):
        errors.append(f"docs/guide.md: missing navigation entry for {page}.md")
    for page in sorted(set(listed) - pages):
        errors.append(f"docs/guide.md: unknown navigation entry {page}.md")

    history = os.path.join(ROOT, "docs", "development-log")
    with open(history + ".md", encoding="utf-8") as f:
        log_index = f.read()
    logs = glob.glob(os.path.join(history, "*.md"))
    for path in logs:
        name = os.path.basename(path)
        if f"](development-log/{name})" not in log_index:
            errors.append(f"docs/development-log.md: missing link to {name}")

    examples = glob.glob(os.path.join(ROOT, "example-apps", "*", "README.md"))
    md_files = sorted(
        logs
        + glob.glob(os.path.join(ROOT, "docs", "*.md"))
        + [
            os.path.join(ROOT, "README.md"),
            os.path.join(ROOT, "AGENTS.md"),
            os.path.join(ROOT, "src", "lowerer", "README.md"),
        ]
        + examples
    )
    rendered_paths = {
        os.path.join(ROOT, "docs", f"{p}.md") for p in (pages | {"guide"})
    }
    anchor_cache = {p: extract_anchors(p, p in rendered_paths or p in examples) for p in md_files}
    # A section bookmark on the old landing page forwards the same fragment.
    destination = ""
    for line in catalog.splitlines():
        item = re.match(r"^- \[.*?\]\(([\w-]+\.md)\)", line)
        if item:
            destination = os.path.join(ROOT, "docs", item[1])
        for alias in re.findall(r'<a id="([^"]+)" class="section-link">', line):
            if alias not in anchor_cache.get(destination, set()):
                errors.append(f"docs/guide.md: missing bookmark target {os.path.basename(destination)}#{alias}")

    for md in md_files:
        rel_md = os.path.relpath(md, ROOT)
        with open(md, encoding="utf-8") as f:
            cleaned = strip_fenced_code(f.read())

        for m in re.finditer(r"(?<!\!)\[([^\]]+)\]\(([^)]+)\)", cleaned):
            target = m.group(2).strip()
            if target.startswith(("http://", "https://", "mailto:")):
                if target.startswith(REPO_BLOB):
                    sub = target[len(REPO_BLOB):]
                    path_part, _, frag = sub.partition("#")
                    full = os.path.normpath(os.path.join(ROOT, path_part))
                    if not os.path.exists(full):
                        errors.append(f"{rel_md}: broken repo link '{target}'")
                    elif frag and full in anchor_cache and frag not in anchor_cache[full]:
                        errors.append(f"{rel_md}: broken anchor '#{frag}' in '{path_part}'")
                continue

            path_part, _, frag = target.partition("#")
            if path_part == "":
                full = md
            else:
                full = os.path.normpath(os.path.join(os.path.dirname(md), path_part))
            if not os.path.exists(full):
                errors.append(f"{rel_md}: broken link '{target}'")
            elif frag and full in anchor_cache and frag not in anchor_cache[full]:
                rel_target = os.path.relpath(full, ROOT)
                errors.append(f"{rel_md}: broken anchor '#{frag}' in '{rel_target}'")

        if md in rendered_paths or md in examples:
            if re.search(r"development-log(?:\.md|/)|overrides\.md", cleaned):
                errors.append(
                    f"{rel_md}: rendered document must not mention development-log.md or overrides.md"
                )

    # Library coverage comes from the published pages alone.
    all_docs_text = ""
    for p in sorted(rendered_paths):
        with open(p, encoding="utf-8") as f:
            all_docs_text += "\n" + f.read()

    for mod_path in sorted(glob.glob(os.path.join(ROOT, "lib", "**", "*.shenmod"), recursive=True)):
        with open(mod_path, encoding="utf-8") as f:
            m = re.search(r"\(name\s+([^\s)]+)\)", f.read())
        if not m:
            continue
        mod_name = m.group(1)
        if mod_name not in all_docs_text:
            errors.append(f"docs/: module '{mod_name}' ({os.path.relpath(mod_path, ROOT)}) is not mentioned")

    # The performance history page includes what tools/perf_history.py writes from perf-history/
    # into build/ when the guide is made: the data must render, and the page name what it gives.
    try:
        errors += perf_history.check(perf_history.render())
    except Exception as e:
        errors.append(f"perf-history/: does not render: {e!r}")

    if errors:
        for err in errors:
            print(f"check-docs: {err}", file=sys.stderr)
        print(f"check-docs: {len(errors)} error(s)", file=sys.stderr)
        return 1

    print(
        f"check-docs: ok ({len(md_files)} markdown files, {len(pages)} guide topics, {len(logs)} history files)"
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
