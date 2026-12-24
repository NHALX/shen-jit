"""Exercise the cold queue bound, native vector context and profiled retirement."""
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory

build = runpy.run_path("tests/shen0/runtime/fixture.py")
env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G")
# Exceed the old four-words-per-byte allowance by eight macOS pages.
branches = """(define many
  0 -> [[return 2] [label 0] [return 2]]
  N -> [[jump-if-false 2 0] | (many (- N 1))])
(let F (shen-jit.install [code parity 1 3 [] (many 8192) []])
  [(F true) (F false)])"""
vectors = """(let F (shen-jit.install [code vec 1 3 [0]
    [[vec-load 15 2 [const 0]] [vec-store 2 [const 0] 15] [return 2]] []])
  (shen-jit.bytes-length (F (shen-jit.bytes 16))))"""
# Exercise both cache entries across collection and revoke one via an alias.
pointers = """(let Copy (shen-jit.install [code copy16 2 5 [0]
      [[word-number 0 [const 0]] [loop 0]
       [prim 4 shen-jit.collect] [vec-load 0 2 0] [vec-store 3 0 0] [return 3]] []])
     Kill (shen-jit.install [code dead16 1 4 [0]
      [[word-number 0 [const 0]] [loop 0]
       [prim 3 shen-jit.pointer-kill 2] [vec-load 0 2 0] [return 2]] []])
     X (shen-jit.bytes 16)
     _ (shen-jit.u8! X 15 207)
     Y (memory.alloc 16)
     Z (shen-jit.bytes 16)
     _ (shen-jit.apply Copy [X Y])
     _ (shen-jit.apply Copy [(shen-jit.pointer-read-only Y) Z])
     Result [(shen-jit.u8 Z 15)
             (trap-error (shen-jit.apply Copy [X (shen-jit.pointer-read-only Y)]) (/. E denied))
             (trap-error (shen-jit.apply Copy [(shen-jit.pointer-sized Y 15) Z]) (/. E short))
             (trap-error (Kill (shen-jit.pointer-sized Y 16)) (/. E dead))]
  (do (memory.free Y) Result))"""
# Nine high local views exceed both cache budgets. Keep sixteen raw
# words live across collection, forcing spills and borrowed homes.
names = range(9)
slots = " ".join(f"[move {20+i} 2]" for i in names)
live = " ".join(f"[word-number {i} [const 0]]" for i in range(16))
read = " ".join(f"[vec-load {i} {20+i} {i}] [vec-mask {i} {i}]" for i in names)
total = " ".join(f"[word+ 0 0 {i}]" for i in range(1, 16))
bases = f"""(let Pressure (shen-jit.install [code wide-views 1 29 [0]
       [{slots} {live} [loop 0] [prim 4 shen-jit.collect] {read} {total}
        [word-box 4 0] [return 4]] []])
     X (shen-jit.bytes 16)
     _ (shen-jit.u8! X 15 207)
  (Pressure X))"""
# Slot 8 is the seventh argument. Slot 9 is a local view. Check that
# byte reads cannot widen SIMD permissions or admit a scaled offset.
cache = """(let Read (shen-jit.install [code high-slot 7 10 [0]
       [[word-number 0 [const 0]] [loop 0] [vec-load 0 8 0]
        [vec-mask 0 0] [word-box 9 0] [return 9]] []])
     Mixed (shen-jit.install [code widths 2 11 []
       [[move 9 2] [word-number 0 3] [loop 0] [word-load8 1 9 0]
        [vec-load 0 9 0] [vec-store 9 0 0] [word-box 10 1] [return 10]] []])
     Units (shen-jit.install [code units 2 11 []
       [[move 9 2] [word-number 0 3] [loop 0] [word-load8 1 9 0]
        [word-load-index 1 9 0] [word-box 10 1] [return 10]] []])
     Revoke (shen-jit.install [code revoke 1 11 [0]
       [[move 9 2] [word-number 0 [const 0]] [loop 0] [vec-load 0 9 0]
        [prim 10 shen-jit.pointer-kill 2] [vec-load 0 9 0] [return 2]] []])
     Y (memory.alloc 17)
     _ (shen-jit.copy-bytes Y 0 "abcdefghijklmnopq" 0 17)
     _ (shen-jit.u8! Y 15 207)
     Result [(shen-jit.apply Read [0 0 0 0 0 0 (shen-jit.pointer-read-only Y)])
             (shen-jit.apply Mixed [Y 1])
             (trap-error (shen-jit.apply Mixed [Y 2]) (/. E short))
             (trap-error (shen-jit.apply Mixed [Y -1]) (/. E negative))
             (trap-error (shen-jit.apply Mixed [(shen-jit.pointer-read-only Y) 0]) (/. E denied))
             (trap-error (shen-jit.apply Mixed [(isolate.share (shen-jit.bytes 16)) 0]) (/. E shared))
             (trap-error (shen-jit.apply Mixed ["abcdefghijklmnop" 0]) (/. E string))
             (trap-error (shen-jit.apply Units [Y 2]) (/. E scaled))
             (trap-error (Revoke (shen-jit.pointer-sized Y 17)) (/. E dead))]
  (do (memory.free Y) Result))"""
for exe in ("build/legacy/c-shen-jit", "build/shen0-native"):
    result = subprocess.check_output([exe, "eval", "-e", branches, "-e", vectors],
                                     env=env, timeout=30)
    assert result.splitlines() == [b"[true false]", b"16"], result
    result = subprocess.check_output([exe, "eval", "-m", "memory", "-e", pointers,
                                      "-e", bases, "-e", cache], env=env, timeout=30)
    assert result.splitlines()[-3:] == [b"[207 denied short dead]", b"294912",
                                       b"[32768 98 short negative denied shared string scaled dead]"], result

# Check both the published keys and the shutdown ownership list, neither
# observable from a guest once the last reference has gone away.
driver = """
(constant launch.image-heap-limit 1048576)
(define launch.storage-run {(handle storage.state) --> i32}
  VM ->
    (if (and (sites.open VM)
             (storage.ensure VM #storage.space.bodies 1)
             (storage.ensure VM #storage.space.compiler #decode.build.words)
             (let E (storage.base VM #storage.space.compiler)
                  _ (vm.store E #decode.build.vm (storage.state.base VM))
                  _ (sites.start (decode.build.make E))
                  Guard (sites.record (decode.build.make E) 64 0 #sites.guard)
                  Owner (sites.record (decode.build.make E) 128 0 #sites.owner)
                  _ (sites.publish VM Owner)
               (and (> Guard 0) (= Guard (sites.get VM 64))
                    (> Owner 0) (= Owner (sites.get VM 128))
                    (do (vm.store (storage.state.base VM) #storage.state.profile 1)
                        (runtime.retire 128 (storage.state.base VM))
                        (and (= (sites.get VM 64) 0) (= (sites.get VM 128) 0)
                             (= (storage.used VM #storage.space.bodies) 1)
                             (= (vm.load (storage.base VM #storage.space.bodies) 0) 128)
                             (= (vm.load (storage.state.base VM) #storage.state.retired) 0))))))
        0 1))
"""
signature = "{i32 --> i32} _" if build["MAC"] else "{i32 --> usize --> i32} _ _"
driver += f"(define main {signature} -> (storage.with 65536))"
with TemporaryDirectory() as directory:
    exe = Path(directory) / "retire"
    build["compile_guest"](exe, build["source"](driver), True)
    subprocess.run([exe], check=True, timeout=30, env=env)
print("cold queue, SIMD and profiled retirement passed")


def evaluate(exe, lines):
    args = [exe, "eval"]
    for expression in lines:
        args.extend(["-e", expression])
    result = subprocess.run(args, text=True, capture_output=True, timeout=150, env=env)
    assert result.returncode == 0 and not result.stderr, (exe, result.returncode, result.stderr)
    return result.stdout


for name in ("sites", "terms"):
    cases = runpy.run_path(f"tests/shen0/runtime/{name}.py")
    cases["check"](Path("build/shen0-native"), Path("build/legacy/c-shen-jit"), evaluate)
