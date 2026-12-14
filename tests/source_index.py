"""Exercise the Shen source index with the temporary native libraries."""
import json
import os
from pathlib import Path
import subprocess
import sys

shen = Path(sys.argv[1]).resolve()
module = Path("tools/source-index.shenmod").resolve().as_posix()
work = Path(sys.argv[2])


def index(*files, success=True):
    result = subprocess.run([shen, "script", module, *files], cwd=work, capture_output=True)
    assert (result.returncode == 0) == success, result
    return result


# Keep a definition-shaped list in data, a repeated name and UTF-8 before
# the opening parenthesis. Loading the source would trigger the error.
source = r'''(error "do not evaluate")
(package p []
  (shen.x.namespace n
    (export f)
    (set template (define fake X -> X))
    \* café *\ (define f {number --> number}
      6 -> 1 \\ TCP
      17 -> 2)
    (defmacro m [m] -> [])))
(define f X -> X)
(defcc <g> X := X;)
(defprolog rel X <--;)
(datatype t)
'''.replace("\n", "\r\n").encode()
path = "two scopes.shen"
(work / path).write_bytes(source)
(work / "bar.shen").write_bytes(b"(define parse [| |RS] -> RS)")
rows = [json.loads(line) for line in index(path, "bar.shen").stdout.splitlines()]
assert [(r["kind"], r["name"]) for r in rows] == [
    ("define", "f"), ("defmacro", "m"), ("define", "f"), ("defcc", "<g>"),
    ("defprolog", "rel"), ("datatype", "t"), ("define", "parse")]
f = rows[0]
assert f["scope"] == [{"kind": "package", "name": "p"}, {"kind": "namespace", "name": "n"}]
assert f["file"] == path and f["signature"] == "{number --> number}"
assert rows[2]["scope"] == [] and rows[2]["signature"] is None
assert rows[-1]["file"] == "bar.shen"
assert source[f["start"]:f["end"]].endswith(b"17 -> 2)")
assert f["line"] == 6 and f["column"] == len("    \\* café *\\ ".encode()) + 1
assert [source[r["start"]:r["end"]] for r in f["rules"]] == [b"6 -> 1", b"17 -> 2"]
assert [(r["line"], r["column"]) for r in f["rules"]] == [(7, 7), (8, 7)]
for invalid in [b"(define bad X -> X", b"(define bad X -> X))"]:
    (work / "bad.shen").write_bytes(b"(define good -> 1)\n" + invalid)
    failure = index("bad.shen", success=False)
    assert not failure.stdout and b"bad.shen:2:" in failure.stderr, failure
assert b"missing.shen" in index("missing.shen", success=False).stderr


def records(*args):
    return [json.loads(line) for line in index(*args).stdout.splitlines()]


def write(name, text):
    # As bytes: on Windows write_text writes \r\n, and the offsets checked are of the text.
    (work / name).write_bytes(text.encode("utf-8"))


# The consumer comes first. Exports accumulate across blocks and can name
# imports, even through a rename. The more specific dotted prefix wins.
client = r'''(shen.x.namespace client
  (use facade => f)
  (use producer => f.deep)
  (import facade public => local)
  (shadow length)
  (externals [global])
  (define length X -> X)
  (define ask {number --> number}
    (pattern X) -> (do (local X) (f.public X) (f.deep.read-it X)
                      (length X) (global X) (fn local)
                      (with-externals [local] (local X))
                      (protect (ignored X)) (f.secret X)) where (local X))
  (define pass -> (function local))
  (define invoke F X -> (F X)))
'''
write("client.shen", client)
write("provider.shen", """(shen.x.namespace facade
  (import producer read-it => impl)
  (export impl => public))
(shen.x.namespace producer (export other))
(shen.x.namespace producer (export actual => read-it)
  (define actual X -> X))
(define global X -> X)
(define global X -> X)
""")
files = ["client.shen", "provider.shen"]
refs = records("--xref", *files)
assert [r["written"] for r in refs] == [
    "local", "f.public", "f.deep.read-it", "length", "global", "local",
    "local", "f.secret", "local", "local", "F"]
for r in refs:
    assert client.encode()[r["start"]:r["end"]].decode() == r["written"]
assert refs[3]["qualified"] == "client.length"
assert refs[4]["status"] == "ambiguous" and len(refs[4]["candidates"]) == 2
assert refs[6]["qualified"] == "local" and refs[6]["status"] == "unresolved"
assert refs[7]["qualified"] is None and refs[7]["status"] == "unknown"
assert refs[-1]["status"] == "dynamic" and not refs[-1]["candidates"]
target, = records("--definition", "facade.public", *files)
assert target["qualified"] == "producer.actual"
links = records("--references", "producer.actual", *files)
assert len(links) == 6 and sum(r["kind"] == "function" for r in links) == 2
assert all(r["candidates"][0]["start"] == target["start"] for r in links)
caller, = records("--callers", "facade.public", *files)
assert caller["caller"]["qualified"] == "client.ask"

write("special.shen", """(package p [free] (define free -> (inner)) (define inner -> (free)))
(shen.x.namespace net (import layout write-layout => store flag-bits)
  (define send B -> (store header B 0 (length (size B)) (flags (flag-bits control ack))))
  (define wrap X -> (:ok (inner X))))
(shen.x.namespace more (use layout => l)
  (define put-value B -> (l.write-layout header B 0 (length (measure B)))))
(shen.x.namespace uncertain (externals (error "never evaluate")) (define example -> (f)))
""")
special = records("--xref", "special.shen")
assert [r["written"] for r in special] == ["inner", "free", "size", "inner", "measure", "f"]
assert [r["qualified"] for r in special[:2]] == ["p.inner", "free"]
assert special[-1]["status"] == "unknown" and special[-1]["caller"]["qualified"] is None


def descriptor(name, requires=""):
    write(name + ".shenmod", f'''(shen.module (version 1) (name {name})
      (requires {requires}) (sources tc- "{name}.shen"))''')


# Only the transitive dependency supplies a visible definition. Reading
# a descriptor must not execute its source, even when it has a main form.
for name, needs in [("consumer", "middle"), ("middle", "leaf"), ("leaf", ""), ("other", "")]:
    descriptor(name, needs)
write("leaf.shen", '(error "never run") (define target -> 1)')
write("middle.shen", '(define unrelated -> 2)')
write("other.shen", '(define target -> 3)')
write("consumer.shen", '(define caller -> (target)) (shen.x.namespace n (define plus -> (fx+ 1 2)))')
modules = ["consumer.shenmod", "middle.shenmod", "other.shenmod", "leaf.shenmod"]
ref, plus = records("--xref", *modules)
assert ref["caller"]["module"] == "consumer"
assert [c["module"] for c in ref["candidates"]] == ["leaf"]
assert plus["qualified"] == "n.fx+"
# A dependency present on the module search path need not be named on
# the command line. Its registered numeric operators stay unqualified.
descriptor("consumer", "numbers")
numeric, = records("--references", "fx+", "consumer.shenmod")
assert numeric["candidates"][0]["module"] == "numbers"
descriptor("consumer", "middle")
descriptor("leaf", "consumer")
assert b"cyclic dependency" in index(*modules, success=False).stderr

trace = Path("tools/source-trace.shenmod").resolve().as_posix()


def annotate(definitions, data, success=True):
    (work / "definitions.jsonl").write_bytes(definitions)
    result = subprocess.run([shen, "script", trace, "definitions.jsonl"], cwd=work,
                            input=data, capture_output=True)
    assert (result.returncode == 0) == success, result
    return result.stdout


def failure(script, tracking=False):
    env = dict(os.environ, SHEN_JIT_TRACE_SOURCES="1" if tracking else "0")
    result = subprocess.run([shen, "script", script], cwd=work, capture_output=True, env=env)
    assert result.returncode != 0, result
    return result.stderr.replace(b"\r\n", b"\n")


write("failure.shen", """(shen.x.namespace failure
  (define inner X -> (hd X))
  (define outer X -> (+ 1 (inner X)))
  (outer 1))""")
plain = index("failure.shen").stdout
rich = index("--excerpts", "failure.shen").stdout
raw = failure("failure.shen")
assert raw.endswith(b"  in failure.inner\n  in failure.outer\n"), raw
tracked = failure("failure.shen", tracking=True)
assert tracked.endswith(b"  in failure.inner @ failure.shen\n  in failure.outer @ failure.shen\n"), tracked
write("failure.shen", '(error "changed after indexing")')
assert annotate(plain, raw) == raw.split(b"  in ")[0] + (
    b"  in failure.inner @ failure.shen:2\n  in failure.outer @ failure.shen:3\n")
assert annotate(rich, raw).endswith(
    b"  in failure.inner @ failure.shen:2\n    (define inner X -> (hd X))\n"
    b"  in failure.outer @ failure.shen:3\n    (define outer X -> (+ 1 (inner X)))\n")

# A redefinition while the old frame is live collapses both into one run.
write("first.shen", '(define same N -> (do (load "second.shen") (+ 1 (same 0)))) (same 1)')
write("second.shen", '(define same N -> (simple-error "new"))')
reload_trace = failure("first.shen")
assert reload_trace.endswith(b"  in same (2 times)\n"), reload_trace
assert annotate(index("first.shen", "second.shen").stdout, reload_trace).endswith(
    b"  in same (2 times) (ambiguous definition)\n")

both = index("first.shen", "second.shen").stdout
reloaded = failure("first.shen", tracking=True)
assert annotate(both, reloaded).endswith(
    b"  in same @ second.shen:1\n  in same @ first.shen:1\n"), reloaded
assert annotate(both, b"  in same (2 times) @ first.shen\n") == b"  in same (2 times) @ first.shen:1\n"
assert annotate(plain, b"  in failure.inner @ stale.shen\n") == b"  in failure.inner @ stale.shen\n"
assert annotate(both + both, reloaded).endswith(b"  in same @ first.shen (ambiguous definition)\n")

# Rebinding an inlined function during its invocation must not redirect its frame.
write("swap.shen", '(define swap X -> (do (load "replacement.shen") (hd X))) '
                   '(define wrapper X -> (+ 1 (swap X))) (wrapper 1)')
write("replacement.shen", '(define swap X -> 42)')
swap = failure("swap.shen", tracking=True)
assert swap.endswith(b"  in swap @ swap.shen\n  in wrapper @ swap.shen\n"), swap

# Reuse of identical code must still distinguish the two installations.
twin = '(define twin 0 -> (hd 0) N -> (do (load "twin-b.shen") (+ 1 (twin 0))))'
write("twin-a.shen", twin + " (twin 1)")
write("twin-b.shen", twin)
twins = failure("twin-a.shen", tracking=True)
assert twins.endswith(b"  in twin @ twin-b.shen\n  in twin @ twin-a.shen\n"), twins

# Both module loading paths. A failed nested load must not leak its scope.
write("broken.shen", '(simple-error "failed load")')
write("nested.shen", '(trap-error (load "broken.shen") (/. E 0)) (define nested X -> (hd X)) (nested 1)')
assert failure("nested.shen", tracking=True).endswith(b"  in nested @ nested.shen\n")
write("typed file.shen", '(define typed-fail { number --> number } X -> (simple-error "bad"))')
write("typed-fail.shenmod", '(shen.module (version 1) (name typed-fail) (sources tc+ "typed file.shen"))')
descriptor("caller", "typed-fail")
# Module loaders catch errors to restore state. Call after loading instead.
write("caller.shen", '(define caller X -> (+ 1 (typed-fail X)))')
write("load.shen", '(module.set-path ["."]) (module.use [caller]) (caller 1)')
module_trace = failure("load.shen", tracking=True)
assert b"  in typed-fail @ " in module_trace and b"typed file.shen\n" in module_trace, module_trace
assert b"  in caller @ " in module_trace and b"caller.shen\n" in module_trace, module_trace

# eval is not a written definition, even when it replaces one.
write("dynamic.shen", '(define dynamic X -> X) (eval [define dynamic X -> [hd X]]) (dynamic 1)')
dynamic = failure("dynamic.shen", tracking=True)
assert dynamic.endswith(b"  in dynamic\n"), dynamic

# Shared code keeps the installed inline origin when a worker compiles first.
write("worker.shen", """(define worker-inner X -> (hd X))
(define worker X -> (+ 1 (worker-inner X)))
(channel.receive (isolate.monitor (isolate.spawn worker [1])))
(worker 1)""")
worker = failure("worker.shen", tracking=True)
assert worker.endswith(b"  in worker-inner @ worker.shen\n  in worker @ worker.shen\n"), worker

long_name = "x" * 64
write("long.shen", '(define ' + long_name + ' X -> "' + 'a' * 40 + 'é")')
long_row, = records("--excerpts", "long.shen")
assert long_row["excerpt"].endswith("aaa..."), long_row
unchanged = (b"  in failure.inner extra\n  in ?\n  in unknown\n  ... 3 more\n  in " +
             long_name.encode() + b"\n" + b"x" * 256 + b"\n")
assert annotate(plain + index("long.shen").stdout, unchanged) == unchanged
assert annotate(plain.rstrip(), b"  in failure.inner (3 times)\r\n  in failure.outer") == (
    b"  in failure.inner (3 times) @ failure.shen:2\r\n  in failure.outer @ failure.shen:3")
assert annotate(b"invalid", raw, success=False) == b""
print("Shen source index checks passed")
