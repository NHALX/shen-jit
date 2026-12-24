"""Promote graphs beyond the old 65,536-entry scratch limit on both launchers."""
import os
from pathlib import Path
import runpy
import subprocess
from tempfile import TemporaryDirectory

source = """
(define long-list
  0 X -> X
  N X -> (long-list (- N 1) [N | X]))

(let L [a b]
     F [defun shared-body [code shared-body 0 3 [L] [[const 2 0] [return 2]] [] L]]
     _ (shen-jit.install F)
     _ (shen-jit.collect)
     Body (shen-jit.inline-body shared-body)
  (if (and (= Body L)
           (= false (shen-jit.inlined? shared-body L))
           (shen-jit.inlined? shared-body Body)
           (shen-jit.same? Body (shared-body)))
      (output "inline identity passed~%")
      (simple-error "inline identity failed")))

(let L (long-list 70000 [])
     F [defun long-value [code long-value 0 3 [[L L]] [[const 2 0] [return 2]] []]]
     _ (shen-jit.install F)
     _ (shen-jit.collect)
     P (long-value)
  (if (and (shen-jit.same? (hd P) (hd (tl P))) (= 70000 (length (hd P))))
      (if (and (shen-jit.trim-heap) (shen-jit.trim-heap))
          (if (= 180000 (length (long-list 180000 [])))
              (output "promotion passed~%")
              (simple-error "regrowth failed"))
          (simple-error "trim failed"))
      (simple-error "promotion failed")))
"""

with TemporaryDirectory() as folder:
    path = Path(folder) / "promotion.shen"
    path.write_text(source)
    reference = "build/legacy/c-shen-jit"
    for exe in (reference, "build/shen0-native"):
        out = subprocess.check_output([exe, "eval", "-l", path], timeout=30,
                                      env=dict(os.environ, SHEN_JIT_MAX_HEAP="64M"))
        assert b"inline identity passed" in out and b"promotion passed" in out
        print(exe, "inline identity and 70,000 shared pairs passed")

    # Fail one publication step at a time, without depending on system
    # memory pressure. Reject both kinds of allocation on a reused leaf.
    build = runpy.run_path("tests/shen0/runtime/fixture.py")
    code = build["source"]()
    for name in ("install.record", "patch.redefine", "install.reserve", "install.allocate"):
        module, local = name.split(".")
        start = code.index(f"(namespace {module} ")
        end = code.index("\n)\n", start)
        marker = f"(define {local} "
        assert code.count(marker, start, end) == 1
        code = (code[:start] + code[start:end].replace(marker, f"(define original-{local} ")
                .replace("(export ", f"(export original-{local} ", 1) + code[end:])
    code += """
(namespace install (import objects value storage)
(define record {(handle storage.state) --> usize --> boolean}
  VM Name -> (and (= false (objects.name? Name (bytes "fail-record")))
                  (original-record VM Name)))

)
(namespace patch (import objects storage value)
(define redefine {(handle storage.state) --> usize --> boolean --> boolean}
  VM Cell Same ->
    (and (= false (objects.name? (bit-or (storage.symbol-at VM Cell) #value.tag.symbol) (bytes "fail-patch")))
         (original-redefine VM Cell Same)))

)
(namespace install (import objects value)
(define reuse? {(ref loader) --> boolean}
  L -> (and (> (loader.previous L) 0)
            (objects.name? (nth (vm.load (loader.roots L) 0) 1) (bytes "reuse-leaf"))))

(define reserve {(ref loader) --> boolean}
  L -> (and (= false (reuse? L)) (original-reserve L)))

(define allocate {(ref loader) --> usize --> usize --> usize --> usize}
  L A B C -> (if (reuse? L) #value.vm.cleared (original-allocate L A B C))))
"""
    probe = Path(folder) / ("fault.exe" if os.name == "nt" else "fault")
    build["compile_guest"](probe, code, True)
    for name in ("fail-record", "fail-patch", "reuse-leaf"):
        form = f"(shen-jit.install [defun {name} [code {name} 0 3 [42] [[const 2 0] [return 2]] []]])"
        if name == "reuse-leaf":
            expr = f"(do {form} {form} (reuse-leaf))"
            expected = b"42"
        else:
            seal = "true" if name == "fail-record" else "false"
            expr = f"(do (shen-jit.sealing {seal}) (trap-error {form} (/. E (error-to-string E))))"
            expected = b"out of memory"
        out = subprocess.check_output([probe, "--image", "build/shen-jit.img", "shen", "eval", "-e", expr],
                                      timeout=30, env=dict(os.environ, SHEN_JIT_MAX_HEAP="64M"))
        assert out.strip() == expected, (name, out)
    print("leaf reuse and both publication failures passed")
