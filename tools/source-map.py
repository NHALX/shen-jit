#!/usr/bin/env python3
"""Build or index a saved program, then resolve its printed frames offline."""

import argparse
import gzip
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import zlib

TOOLS = Path(__file__).resolve().parent
LIMIT = 64 << 20  # source-trace's definition index limit


def digest(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for block in iter(lambda: f.read(1 << 20), b""):
            h.update(block)
    return h.hexdigest()


def script(shen, name):
    return [shen, "script", (TOOLS / (name + ".shenmod")).as_posix()]


def definitions(args):
    command = script(args.shen, "source-index")
    if args.excerpts:
        command.append("--excerpts")
    command.extend(args.sources)
    # Keep the names and coordinates the trace filter uses, including
    # duplicates. Only --excerpts adds source text.
    data = bytearray()
    with tempfile.TemporaryFile() as output:
        subprocess.run(command, stdout=output, check=True)
        output.seek(0)
        for line in output:
            row = json.loads(line)
            if row["kind"] != "define" or not row["qualified"]:
                continue
            entry = {k: row[k] for k in ("kind", "qualified", "file", "line")}
            if args.excerpts:
                entry["excerpt"] = row["excerpt"]
            data.extend(json.dumps(entry, ensure_ascii=False, separators=(",", ":")).encode())
            data.append(10)
            if len(data) > LIMIT:
                raise ValueError("definition index exceeds 64 MiB")
    return data


def save(args, path):
    data = definitions(args)
    if args.action == "build":
        command = [args.shen, "build", *args.sources, "-o", args.exe]
        if args.mode:
            command.append(args.mode)
        for name in args.keep:
            command.extend(["--keep", name])
        for pair in args.dispatch:
            command.extend(["--dispatch", *pair])
        subprocess.run(command, check=True)

    header = f"shen-map-v1 {digest(args.exe)} {hashlib.sha256(data).hexdigest()}\n"
    # Publish a complete sidecar even if the previous build had a map.
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        temp = Path(directory) / "map"
        with temp.open("wb") as output:
            output.write(header.encode("ascii"))
            output.write(gzip.compress(data, mtime=0))
        os.replace(temp, path)


def trace(args, path):
    with path.open("rb") as source:
        header = source.readline(160).split()
        if len(header) != 3 or header[0] != b"shen-map-v1":
            raise ValueError("invalid source map header")
        if header[1] != digest(args.exe).encode("ascii"):
            raise ValueError("source map does not match the executable")
        try:
            with gzip.GzipFile(fileobj=source) as payload:
                data = payload.read(LIMIT + 1)
        except (OSError, EOFError, zlib.error) as error:
            raise ValueError("invalid or incomplete source map") from error
        if len(data) > LIMIT or header[2] != hashlib.sha256(data).hexdigest().encode("ascii"):
            raise ValueError("invalid or incomplete source map")
    # Feed the verified snapshot to the existing filter. No source tree,
    # grammar or execution of the mapped program is required here.
    with tempfile.TemporaryDirectory() as directory:
        index = Path(directory) / "definitions.jsonl"
        index.write_bytes(data)
        subprocess.run([*script(args.shen, "source-trace"), index.as_posix()], check=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("--shen", default="build/shen-jit")
    commands = parser.add_subparsers(dest="action", required=True)
    build = commands.add_parser("build", help="build a module and write EXE.shenmap")
    build.add_argument("sources", nargs=1, metavar="MODULE.shenmod")
    build.add_argument("-o", dest="exe", required=True, metavar="EXE")
    mode = build.add_mutually_exclusive_group()
    for option in ("--open", "--closed"):
        mode.add_argument(option, dest="mode", action="store_const", const=option)
    build.add_argument("--keep", action="append", default=[], metavar="FUNCTION")
    build.add_argument("--dispatch", action="append", nargs=2, default=[], metavar=("CALLER", "FUNCTION"))
    create = commands.add_parser("create", help="index matching sources for an existing executable")
    create.add_argument("exe", metavar="EXE")
    create.add_argument("sources", nargs="+", metavar="SOURCE")
    for command in (build, create):
        command.add_argument("--excerpts", action="store_true", help="include first lines of definitions")
    annotate = commands.add_parser("trace", help="check EXE.shenmap and annotate stdin")
    annotate.add_argument("exe", metavar="EXE")
    annotate.add_argument("--map", type=Path, help="use a separately archived map")
    args = parser.parse_args()
    path = Path(args.exe + ".shenmap")
    if args.action == "trace":
        trace(args, args.map or path)
    else:
        save(args, path)


if __name__ == "__main__":
    try:
        main()
    except subprocess.CalledProcessError as error:
        sys.exit(error.returncode)
    except (OSError, ValueError) as error:
        sys.exit(f"source-map: {error}")
