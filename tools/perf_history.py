#!/usr/bin/env python3
"""Write the guide's Performance history page from perf-history/: the releases' sizes, from
sizes.json, and each machine's runs, which tests/bench/history.py makes. A run is never
rewritten: the first measures every release, and a later one only the releases that are
new, beside two on record, by which it is scaled and checked; series() merges them. Each
release a run adds is a file of its own, runs/MACHINE-PLATFORM/SERIES/VERSION.json. The page is docs/performance-history.md. Its charts are files in
perf-history/charts/, which the page names in fenced blocks marked chart: pandoc's filter and
tools/guide.shen put each file in the page as it is. A machine's file holds its runs as JSON
beside static charts, which site/perf-history.js, put in the page the same way, replaces with
a view to explore them.

    python3 tools/perf_history.py           rewrite the page and its charts
    python3 tools/perf_history.py --check   fail if they are not what the data gives

check-docs runs the check, so the page cannot drift from its data."""

from html import escape
import glob
import json
import os
import re
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PAGE = os.path.join(ROOT, "docs", "performance-history.md")
DATA = os.path.join(ROOT, "perf-history")
SCRIPT = os.path.join(ROOT, "site", "perf-history.js")
REPO_BLOB = "https://github.com/tizoc/shen-jit/blob/main/"
PLATFORMS = (
    ("macos-arm64", "macOS arm64"),
    ("linux-arm64", "Linux arm64"),
    ("linux-x86_64", "Linux x86-64"),
    ("windows-x86_64", "Windows x86-64"),
    ("linux-arm64-static", "Linux arm64, static"),
    ("linux-x86_64-static", "Linux x86-64, static"),
)
PLATFORM_NAMES = dict(PLATFORMS)
MINUS = "−"

INTRO = """\
# Performance history

How the size, speed and memory of Shen/JIT's releases compare. Every number here comes
from the published release archives, as users install them.

For each machine, choose a measure and two releases: each workload shows how far the
second is from the first, with the spread of its runs and the run's noise, and choosing
a workload shows every run of it in each release. Hover over a mark for its values.
Without JavaScript, the page shows a panel per workload instead, each release relative to
the newest, on a scale every panel of the chart shares.

Timings depend on the machine, so each machine's numbers come from runs on it alone. Its
first run measures every release together, alternating between them. A later run measures
only the new releases, beside two on record: it scales them by how it measured the first
against its record, and is kept only if the second then matches its record. The data, with
every sample, is in the repository's [perf-history](https://github.com/tizoc/shen-jit/blob/main/perf-history)
directory. To measure the releases on your own machine, see
[Measure the performance history](building.md#measure-the-performance-history).
"""

WORKLOADS = ("The workloads are starting the executable, the kernel's test suite and its extension "
             "tests, four problems for the kernel's THORN prover, loading the `datalog`, `http` and "
             "`git` libraries, and building a closed numeric program and running it.")


def version_key(v):
    return tuple(int(x) if x.isdigit() else x for x in re.split(r"[.-]", v))


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


TIMED = ("wall_ms", "cpu_ms", "peak_rss_mib")
# The figures a run that adds releases is scaled by: times move with the machine's state.
# Memory does not, and its noise only adds pages, so it is compared by its smallest sample.
SCALED = ("wall_ms", "cpu_ms")
# Counts a release gives the same in every run. Native code's size and the peak heap move a little
# with addresses and paths: 0.18's peak heap in one workload was 32767 KB in one run, 32768 in two.
EXACT = ("collections", "code_objects")
# How far a reference may move from its record, after scaling, unless the noise is larger.
TOLERANCE = 0.05


def run_order(run_id):
    """A run's id is its date, with -2, -3 and so on for later runs on the same day."""
    n = run_id[11:]
    return run_id[:10], int(n) if n.isdigit() else 1


RUN_FIELDS = ("id", "date", "kind", "series", "references", "machine", "harness", "memory", "launcher_rss_mib")


def run_files(run):
    """A run as the files it is kept in, {SERIES/VERSION.json: content}: one for each release it
    adds, with what the run was and the release's results. The newest of them also has the
    second run of the release that ran twice, and, in a run that adds releases, the run's
    results for the releases on record it ran beside, and its check."""
    refs = run.get("references", [])
    added = [r for r in run["releases"] if r["version"] not in refs]
    meta = {k: run[k] for k in RUN_FIELDS if k in run}
    files = {}
    for rel in added:
        v = rel["version"]
        doc = {"format": 2, "version": v, "run": meta,
               "release": {k: x for k, x in rel.items() if k != "version"},
               "workloads": {name: row[v] for name, row in run["workloads"].items()}}
        if rel is added[-1]:
            label = run["repeat"]["label"]
            doc["again"] = {"of": run["repeat"]["of"],
                            "workloads": {name: row[label] for name, row in run["workloads"].items() if label in row}}
            if refs:
                by = {r["version"]: r for r in run["releases"]}
                doc["beside"] = {ref: {"release": {k: x for k, x in by[ref].items() if k != "version"},
                                       "workloads": {name: row[ref] for name, row in run["workloads"].items()}}
                                 for ref in refs}
                doc["check"] = run.get("check", {})
        files[f"{run['series']}/{v}.json"] = doc
    return files


def runs_of(folder):
    """A machine's runs, oldest first, each with its id, put back together from their files."""
    grouped = {}
    for path in sorted(glob.glob(os.path.join(folder, "*", "*.json"))):
        doc = load(path)
        grouped.setdefault(doc["run"]["id"], []).append(doc)
    runs = []
    for run_id, docs in grouped.items():
        run = dict(docs[0]["run"], releases=[], workloads={})

        def put(version, release, workloads):
            run["releases"].append(dict(release, version=version))
            for name, cell in workloads.items():
                run["workloads"].setdefault(name, {})[version] = cell

        for doc in docs:
            put(doc["version"], doc["release"], doc["workloads"])
            for ref, b in doc.get("beside", {}).items():
                put(ref, b["release"], b["workloads"])
            if "again" in doc:
                label = doc["again"]["of"] + " again"
                run["repeat"] = {"label": label, "of": doc["again"]["of"]}
                for name, cell in doc["again"]["workloads"].items():
                    run["workloads"].setdefault(name, {})[label] = cell
            if "check" in doc:
                run["check"] = doc["check"]
        run["releases"].sort(key=lambda r: version_key(r["version"]))
        runs.append((run, run_id))
    return sorted(runs, key=lambda r: run_order(r[1]))


def dumps(doc):
    """JSON with each object or list that holds only numbers, strings or lists of them on one
    line, so a release's file reads a line per figure, with its median and samples."""
    def out(x, indent):
        def scalars(v):
            return not isinstance(v, (dict, list)) or \
                (isinstance(v, list) and not any(isinstance(y, (dict, list)) for y in v))
        if not isinstance(x, (dict, list)) or all(scalars(v) for v in (x.values() if isinstance(x, dict) else x)):
            return json.dumps(x, separators=(", ", ": "))
        pad = " " * (indent + 1)
        if isinstance(x, dict):
            items = [f"{pad}{json.dumps(k)}: {out(v, indent + 1)}" for k, v in x.items()]
            return "{\n" + ",\n".join(items) + "\n" + " " * indent + "}"
        return "[\n" + ",\n".join(pad + out(v, indent + 1) for v in x) + "\n" + " " * indent + "]"
    return out(doc, 0) + "\n"


def run_noise(run, name, metric):
    """How far the second run of the run's newest release was from the first."""
    row = run["workloads"].get(name, {})
    a, b = row.get(run["repeat"]["of"], {}), row.get(run["repeat"]["label"], {})
    if metric in a and metric in b and a[metric]["median"]:
        return abs(b[metric]["median"] / a[metric]["median"] - 1)
    return None


def compare(table, run):
    """How a run that adds releases measured its references against the values on record in
    table: for each workload, the factors that take its first reference's medians to those on
    record, how far each other reference then is from its record, how far each reference's
    smallest memory sample is from its record's, and the exact counts or availability that
    differ, as text."""
    first, others = run["references"][0], run["references"][1:]
    factors, moved, mismatched = {}, {}, []
    for name, row in run["workloads"].items():
        known = table.get(name, {})
        factors[name] = {}
        for metric in SCALED:
            a, b = known.get(first, {}).get(metric), row.get(first, {}).get(metric)
            if a and b and b["median"]:
                factors[name][metric] = a["median"] / b["median"]
        for v in run["references"]:
            was, now = known.get(v, {}), row.get(v, {})
            if ("unavailable" in was) != ("unavailable" in now):
                mismatched.append(f"{name} in {v}: {'un' if 'unavailable' in now else ''}available now, "
                                  f"{'un' if 'unavailable' in was else ''}available on record")
            for c in EXACT:
                x, y = was.get("counters", {}).get(c), now.get("counters", {}).get(c)
                if x is not None and y is not None and x != y:
                    mismatched.append(f"{name}, {c} in {v}: {y} now, {x} on record")
        for v in others:
            for metric, factor in factors[name].items():
                a, b = known.get(v, {}).get(metric), row.get(v, {}).get(metric)
                if a and b and a["median"]:
                    moved.setdefault(name, {}).setdefault(metric, {})[v] = b["median"] * factor / a["median"] - 1
        for v in run["references"]:
            a, b = known.get(v, {}).get("peak_rss_mib"), row.get(v, {}).get("peak_rss_mib")
            if a and b and min(a["samples"]):
                moved.setdefault(name, {}).setdefault("peak_rss_mib", {})[v] = \
                    min(b["samples"]) / min(a["samples"]) - 1
    return factors, moved, mismatched


def scaled(cell, factors):
    out = dict(cell)
    for metric, f in factors.items():
        if metric in cell:
            out[metric] = {"median": cell[metric]["median"] * f, "samples": [x * f for x in cell[metric]["samples"]]}
    return out


def series(runs):
    """A machine's latest series, as one run: its last full run and the runs that added
    releases to it. An added release's timings are scaled by its factors from compare(). A
    workload's noise is the largest of each run's noise and of how far its references moved."""
    starts = [i for i, (run, _) in enumerate(runs) if run.get("kind", "full") == "full"]
    if not starts:
        return None
    full = runs[starts[-1]][0]
    members = [runs[starts[-1]]] + [rf for rf in runs[starts[-1] + 1:] if rf[0].get("series") == full.get("series")]
    table, releases, noise, added = {}, {}, {}, []

    def note(name, metric, value):
        if value is not None:
            by = noise.setdefault(name, {})
            by[metric] = max(by.get(metric, 0), abs(value))

    for run, file in members:
        refs = run.get("references", [])
        factors, moved = (compare(table, run)[:2]) if refs else ({}, {})
        new = [r for r in run["releases"] if r["version"] not in refs]
        releases.update((r["version"], r) for r in new)
        for name, row in run["workloads"].items():
            for r in new:
                table.setdefault(name, {})[r["version"]] = scaled(row[r["version"]], factors.get(name, {}))
            for metric in TIMED:
                note(name, metric, run_noise(run, name, metric))
                for e in moved.get(name, {}).get(metric, {}).values():
                    note(name, metric, e)
        if refs:
            added.append((run, [r["version"] for r in new]))
    latest = members[-1][0]
    oses = []
    for run, _ in members:
        if run["machine"]["os"] not in oses:
            oses.append(run["machine"]["os"])
    merged = {"series": full.get("series"), "machine": latest["machine"], "oses": oses, "date": full["date"],
              "last_date": latest["date"], "harness": full["harness"], "memory": full.get("memory"),
              "releases": sorted(releases.values(), key=lambda r: version_key(r["version"])),
              "workloads": table, "noise_by": noise, "full": full, "added": added}
    if "launcher_rss_mib" in latest:
        merged["launcher_rss_mib"] = latest["launcher_rss_mib"]
    return merged


def drift(merged, run):
    """Why a run that adds releases to merged cannot be kept, if it cannot: an exact count that
    differs, or a reference that moved from its record by more than TOLERANCE, or twice the
    noise, after scaling."""
    _, moved, problems = compare(merged["workloads"], run)
    for name, by in moved.items():
        for metric, vs in by.items():
            tol = max(TOLERANCE, 2 * merged["noise_by"].get(name, {}).get(metric, 0),
                      2 * (run_noise(run, name, metric) or 0))
            for v, e in vs.items():
                if abs(e) > tol:
                    problems.append(f"{name}, {metric} of {v}: {signed(e)} from its record"
                                    f"{' after scaling' if metric in SCALED else ', smallest samples'}, "
                                    f"beyond {tol * 100:.1f}%")
    return problems


def machines():
    """Each machine's latest series, in the order of their folders, with the folder's name."""
    found = []
    for folder in sorted(glob.glob(os.path.join(DATA, "runs", "*"))):
        merged = series(runs_of(folder)) if os.path.isdir(folder) else None
        if merged:
            found.append((merged, os.path.basename(folder)))
    return found


def slug(text):
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def signed(fraction):
    pct = f"{abs(fraction) * 100:.1f}%"
    return "no change" if pct == "0.0%" else (MINUS if fraction < 0 else "+") + pct


# --- Charts ------------------------------------------------------------------------------------
# A chart is a grid of panels, three to a row. Each panel draws one series over the releases,
# as each value over the newest's, on a scale every panel shares, with the noise of the run as
# a band around the newest when there is one. Colors are the guide's own variables, so the
# charts follow its light and dark themes.

WIDTH, COLUMNS, GAP = 720, 3, 24
PANEL_H, PLOT_TOP, PLOT_H = 118, 38, 56


def chart(label, versions, panels, unit):
    """An SVG grid. panels is [(name, {version: value}, noise or None)], unit formats a value."""
    ratios = []
    for _, values, noise in panels:
        ref = reference(versions, values)
        if ref:
            ratios += [v / ref for v in values.values() if v is not None]
            if noise:
                ratios += [1 - noise, 1 + noise]
    lo, hi = min(ratios + [1.0]), max(ratios + [1.0])
    pad = max((hi - lo) * 0.12, 0.01)
    lo, hi = lo - pad, hi + pad
    rows = (len(panels) + COLUMNS - 1) // COLUMNS
    height = rows * PANEL_H + (rows - 1) * 8
    pw = (WIDTH - GAP * (COLUMNS - 1)) / COLUMNS
    out = [f'<svg class="perf-chart" viewBox="0 0 {WIDTH} {height}" width="100%" role="group" '
           f'aria-label="{escape(label)}" style="font-family: var(--sans); font-size: 12px">']
    for i, (name, values, noise) in enumerate(panels):
        x0, y0 = (i % COLUMNS) * (pw + GAP), (i // COLUMNS) * (PANEL_H + 8)
        out += panel(name, versions, values, noise, unit, x0, y0, pw, lo, hi)
    out.append("</svg>")
    return "\n".join(out) + "\n"


def reference(versions, values):
    known = [v for v in versions if values.get(v) is not None]
    return values[known[-1]] if known else None


def panel(name, versions, values, noise, unit, x0, y0, w, lo, hi):
    known = [v for v in versions if values.get(v) is not None]
    out = [f'<g transform="translate({x0:.1f} {y0})">',
           f'<text x="0" y="14" fill="var(--ink)" font-weight="600">{escape(name)}</text>']
    if not known:
        out += ['<text x="0" y="32" fill="var(--muted)">not available</text>', "</g>"]
        return out
    ref, newest, oldest = values[known[-1]], known[-1], known[0]
    out.append(f'<text x="{w:.1f}" y="14" text-anchor="end" fill="var(--ink)">{escape(unit(ref))}</text>')
    if oldest != newest:
        change = f"{signed(ref / values[oldest] - 1)} since {oldest}"
        out.append(f'<text x="{w:.1f}" y="29" text-anchor="end" fill="var(--muted)" font-size="11">'
                   f'{escape(change)}</text>')

    def x(v):
        n = len(versions)
        return 8 + (w - 16) * (versions.index(v) / (n - 1) if n > 1 else 0.5)

    def y(r):
        return PLOT_TOP + PLOT_H * (hi - r) / (hi - lo)

    if noise:
        out.append(f'<rect x="0" y="{y(1 + noise):.1f}" width="{w:.1f}" '
                   f'height="{y(1 - noise) - y(1 + noise):.1f}" fill="var(--rule)" fill-opacity="0.6"/>')
    out.append(f'<line x1="0" x2="{w:.1f}" y1="{y(1):.1f}" y2="{y(1):.1f}" stroke="var(--rule)" '
               f'stroke-width="1" stroke-dasharray="3 3"/>')
    run = []
    for v in versions + [None]:
        if v is not None and values.get(v) is not None:
            run.append(f"{x(v):.1f},{y(values[v] / ref):.1f}")
            continue
        if len(run) > 1:
            out.append(f'<polyline points="{" ".join(run)}" fill="none" stroke="var(--link)" '
                       f'stroke-width="2" stroke-linejoin="round"/>')
        run = []
    for v in known:
        r = values[v] / ref
        tip = f"{v}: {unit(values[v])}" + ("" if v == newest else f", {signed(r - 1)} from {newest}")
        out.append(f'<g><title>{escape(tip)}</title>'
                   f'<circle cx="{x(v):.1f}" cy="{y(r):.1f}" r="4" fill="var(--link)" '
                   f'stroke="var(--bg)" stroke-width="2"/>'
                   f'<circle cx="{x(v):.1f}" cy="{y(r):.1f}" r="11" fill="transparent"/></g>')
    base = PLOT_TOP + PLOT_H + 16
    out.append(f'<text x="{x(versions[0]):.1f}" y="{base}" fill="var(--muted)" font-size="11">'
               f'{escape(versions[0])}</text>')
    if len(versions) > 1:
        out.append(f'<text x="{x(versions[-1]):.1f}" y="{base}" text-anchor="end" fill="var(--muted)" '
                   f'font-size="11">{escape(versions[-1])}</text>')
    out.append("</g>")
    return out


def scale_note(versions, panels):
    """The range a chart's scale covers, for the text under it."""
    ratios = []
    for _, values, _ in panels:
        ref = reference(versions, values)
        if ref:
            ratios += [v / ref for v in values.values() if v is not None]
    if not ratios:
        return ""
    lo, hi = f"{min(ratios) * 100:.0f}%", f"{max(ratios) * 100:.0f}%"
    if lo == hi:
        return f"Across this chart, releases differ from {versions[-1]} by less than 0.5%."
    return f"Across this chart, releases range from {lo} to {hi} of {versions[-1]}."



def bytes_unit(b):
    return f"{b / 1e6:.2f} MB"


def ms_unit(ms):
    return f"{ms:,.0f} ms" if ms >= 100 else f"{ms:.1f} ms" if ms >= 10 else f"{ms:.2f} ms"


def mib_unit(m):
    return f"{m:.1f} MiB"


# --- The page ----------------------------------------------------------------------------------

def chart_block(charts, name, svg):
    charts[name] = svg
    path = os.path.relpath(os.path.join(DATA, "charts", name), ROOT).replace(os.sep, "/")
    return ["```chart", path, "```", ""]


def sizes_section(charts):
    path = os.path.join(DATA, "sizes.json")
    releases = load(path)["releases"] if os.path.exists(path) else {}
    lines = ["## Executable size", ""]
    if not releases:
        return lines + ["No release has been recorded yet.", ""]
    versions = sorted(releases, key=version_key)
    panels = []
    for plat, label in PLATFORMS:
        values = {v: releases[v]["platforms"].get(plat, {}).get("shen_jit_bytes") for v in versions}
        if any(values.values()):
            panels.append((label, values, None))
    lines += ["The size of `shen-jit` in each release's archive, which does not depend on where it is "
              "measured. " + scale_note(versions, panels), ""]
    return lines + chart_block(charts, "size.svg", chart("Executable size by platform", versions, panels,
                                                          bytes_unit))


def metric_panels(snap, metric):
    versions = [r["version"] for r in snap["releases"]]
    panels = []
    for name, row in snap["workloads"].items():
        values = {v: row[v][metric]["median"] if metric in row.get(v, {}) else None for v in versions}
        panels.append((name, values, snap["noise_by"].get(name, {}).get(metric)))
    return versions, panels


MEASURES = (("wall_ms", "Wall time", "ms"), ("cpu_ms", "CPU time", "ms"), ("peak_rss_mib", None, "MiB"),
            ("collections", "Collections", ""), ("peak_heap_kb", "Peak heap", "KB"),
            ("native_code_kb", "Native code generated", "KB"), ("code_objects", "Code objects compiled", ""))


def runs(snap):
    """A machine's runs for the page's script: each workload's samples, or a count's single value,
    by measure and release, with the run's noise for each timed measure."""
    versions = [r["version"] for r in snap["releases"]]
    memory = snap.get("memory") or "peak resident set"
    present, workloads = [], []
    for name, row in snap["workloads"].items():
        w = {"name": name, "runs": {}, "noise": {}}
        for key, _, _ in MEASURES:
            by = {}
            for v in versions:
                cell = row.get(v, {})
                if key in cell:
                    by[v] = [float(f"{x[0] if isinstance(x, list) else x:.4g}") for x in cell[key]["samples"]]
                elif key in cell.get("counters", {}):
                    by[v] = [cell["counters"][key]]
            if by:
                w["runs"][key] = by
                if key not in present:
                    present.append(key)
            if key in snap["noise_by"].get(name, {}):
                w["noise"][key] = round(snap["noise_by"][name][key], 5)
        workloads.append(w)
    measures = [[key, label or memory[0].upper() + memory[1:], unit]
                for key, label, unit in MEASURES if key in present]
    return {"versions": versions, "measures": measures, "workloads": workloads}


def ranges(versions):
    return f"{versions[0]} to {versions[-1]}" if len(versions) > 2 else and_list(versions)


def series_section(snap, folder, charts):
    m = snap["machine"]
    dates = snap["date"] + ("" if snap["last_date"] == snap["date"] else f" to {snap['last_date']}")
    title = f"{m['name']}, {PLATFORM_NAMES.get(m['platform'], m['platform'])}, {dates}"
    rounds, full = snap["harness"]["rounds"], snap["full"]
    oses = snap["oses"][0] + "".join(f", then {o}" for o in snap["oses"][1:])
    text = (f"{'' if m['cpu'] == m['name'] else m['cpu'] + ', '}{oses}. "
            f"Releases {ranges([r['version'] for r in full['releases']])} ran together on {full['date']}, "
            f"each workload {rounds} time{'' if rounds == 1 else 's'} after a checked warm-up, with the tests of "
            f"kernel {snap['harness']['kernel']}. ")
    if len(snap["added"]) == 1:
        (run, vs), = snap["added"]
        first, second = (run["references"] + run["references"])[:2]
        text += (f"A later run added {and_list(vs)} on {run['date']}, beside {first} and {second}, on record: "
                 f"its timings are scaled by how it measured {first} against its record, and it was kept "
                 f"because {second} then matched its record. ")
    elif snap["added"]:
        text += ("Later runs added " + and_list([f"{and_list(vs)} on {run['date']}" for run, vs in snap["added"]])
                 + ". Each ran beside two releases on record: its timings are scaled by how it measured the "
                 "newer against its record, and it was kept because the older then matched its record. ")
    text += ("The newest release of each run also ran a second time: how far its two medians differed is the "
             + ("run's noise, and for a run that added releases, so is how far the release it was checked by "
                "moved. " if snap["added"] else "run's noise. ")
             + f"A change inside the noise means nothing. {WORKLOADS} The counts are what `SHEN_JIT_STATS=1` "
             "reported on one more run, which does not depend on the machine's speed. "
             f"[The data]({REPO_BLOB}perf-history/runs/{folder}) has every run.")
    lines = [f"### {title}", "", text, ""]
    static = []
    for metric, heading, unit, what in (
            ("wall_ms", "Time", ms_unit, "median wall time"),
            ("peak_rss_mib", "Memory", mib_unit, f"median {snap.get('memory', 'peak resident set')}")):
        versions, panels = metric_panels(snap, metric)
        note = scale_note(versions, panels)
        if metric == "peak_rss_mib" and "launcher_rss_mib" in snap:
            note += (f" Linux counts the launcher in the peak: /bin/true reported "
                     f"{snap['launcher_rss_mib']:.1f} MiB, so a peak near that is an upper bound.")
        static += [f'<p class="perf-caption"><strong>{heading}</strong>: {escape(what)} of each workload. '
                   f'{escape(note)}</p>', chart(f"{what} by workload, {title}", versions, panels, unit)]
    data = json.dumps(runs(snap), separators=(",", ":")).replace("</", "<\\/")
    fragment = ('<div class="perf-app">\n<div class="perf-static">\n' + "\n".join(static) + "</div>\n"
                '<script type="application/json" class="perf-data">' + data + "</script>\n</div>\n")
    lines += chart_block(charts, f"{slug(m['name'] + '-' + m['platform'])}.html", fragment)
    unavailable = {}
    for name, row in snap["workloads"].items():
        for v in [r["version"] for r in snap["releases"]]:
            if "unavailable" in row.get(v, {}):
                unavailable.setdefault(name, []).append(v)
    if unavailable:
        lines += ["A workload a release cannot run has no mark for it: "
                  + "; ".join(f"{name} in {and_list(vs)}" for name, vs in unavailable.items()) + ".", ""]
    return lines


def and_list(items):
    return items[0] if len(items) == 1 else ", ".join(items[:-1]) + " and " + items[-1]


def render():
    """The page and its charts, as {path: text}."""
    charts = {}
    lines = [INTRO] + sizes_section(charts) + ["## Time and memory", ""]
    snaps = machines()
    if not snaps:
        lines += ["No machine has been measured yet.", ""]
    for snap, folder in snaps:
        lines += series_section(snap, folder, charts)
    if snaps:
        with open(SCRIPT, encoding="utf-8") as f:
            lines += chart_block(charts, "explore.html", "<script>\n" + f.read() + "</script>\n")
    files = {PAGE: "\n".join(lines).rstrip("\n") + "\n"}
    files.update({os.path.join(DATA, "charts", name): svg for name, svg in charts.items()})
    return files


def drawn():
    return glob.glob(os.path.join(DATA, "charts", "*.svg")) + glob.glob(os.path.join(DATA, "charts", "*.html"))


def stale(files):
    """What differs from the files on disk: changed or missing files, and charts no longer drawn."""
    wrong = []
    for path, text in files.items():
        try:
            with open(path, encoding="utf-8") as f:
                if f.read() != text:
                    wrong.append(path)
        except OSError:
            wrong.append(path)
    wrong += [p for p in drawn() if p not in files]
    return [os.path.relpath(p, ROOT) for p in sorted(wrong)]


def write(files):
    for path in drawn():
        if path not in files:
            os.remove(path)
    for path, text in files.items():
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)


def main():
    files = render()
    if sys.argv[1:] == ["--check"]:
        wrong = stale(files)
        if wrong:
            print("perf_history: not what perf-history/ gives: " + ", ".join(wrong)
                  + "; run make perf-history-page", file=sys.stderr)
            return 1
        return 0
    if sys.argv[1:]:
        print(__doc__, file=sys.stderr)
        return 2
    write(files)
    return 0


if __name__ == "__main__":
    sys.exit(main())
