"""Run from the repository root after building the study image."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

kernel = Path(sys.argv[1]).resolve()
binary = Path("build/shen-jit").resolve()
image = Path("build/study.img").resolve()
filename = "broken.shen"
prefix = "(define bad { number --> number } "


def run(expr, status=0):
    p = subprocess.run([binary, "eval", "-e", expr], cwd=root, timeout=30, capture_output=True,
                       env=dict(os.environ, SHEN_JIT_IMAGE=str(image)))
    assert p.returncode == status, (expr, p)
    return (p.stderr if status else p.stdout).decode().splitlines()


def compare(text, count=None):
    # Both checkers receive the same object. The independent kernel
    # checker must agree on success, failure, text and inference cost.
    source.write_bytes(text.encode())
    probe = '''(tc +)
      (let F (hd (study.copy.shen.process-sexprs (study.read (read-file-as-string "broken.shen"))))
           I (value shen.*gensym*) A (inferences)
           R (trap-error [ok (shen.typecheck F (intern "A"))] (/. E [raised (error-to-string E)]))
           J (value shen.*gensym*) B (inferences)
           U (trap-error [ok (study.copy.shen.typecheck (source-type.new []) F (intern "A"))] (/. E [raised (error-to-string E)]))
           C (inferences)
        [(and (= R U) (= (- J I) (- (value shen.*gensym*) J))) (- B A) (- C B)])'''
    line, = run(probe)
    same, before, after = line.strip("[]").split()
    assert same == "true" and before == after and int(before) > 0, (text, line)
    assert count is None or int(before) == count, (text, line)


def failure(marked, rule=1, count=None, expansion=False, multi=False, hint=None, reason=None):
    before, rest = marked.split("«")
    expr, after = rest.split("»")
    text = before + expr + after
    if not multi:
        compare(text, count)
    source.write_bytes(text.encode())
    start = len(before.encode())
    line = before.count("\n") + 1
    column = len(before.split("\n")[-1].encode()) + 1
    label = f"{line}:{column} [{start},{start+len(expr.encode())})"
    if expansion:
        label += " (expansion)"
    msg = "shen-jit: uncaught error: type error"
    if rule:
        msg += f" in rule {rule} of bad"
    trace = run('(study.load "broken.shen")', status=1)
    module = run('(module.load "broken.shenmod")', status=1)
    assert module[0] == trace[0] == msg, (text, trace, module)
    assert f"broken.shen:{label}" in module[2], (text, module)
    expected = f"  @ {filename}:{label}"
    if hint:
        expected += " " + hint
    assert expected in trace, (text, trace, expected)
    if reason:
        assert "    " + reason in trace, (text, trace, reason)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    source = root / filename
    (root / "broken.shenmod").write_text(
        '(shen.module (version 1) (name broken) (sources tc+ "broken.shen"))')
    equality = "Expected number, but = is declared to return boolean."
    string = "Expected number, found a string literal."
    numeric = "Expected boolean, found a numeric literal."
    first = "Argument 1 of + requires number."
    second = "Argument 2 of + requires number."
    failure(prefix + "X -> (if (= X X) 1 «(= X X)»))", count=333, hint=equality)
    failure(prefix + "X -> (let Y (= X X) (if Y 1 «(= X X)»)))", count=453, hint=equality)
    failure(prefix + "X -> (+ X X) where «(+ X X)»)", count=93, hint="Expected boolean, but + is declared to return number.")
    failure(prefix + "X -> (let Y (+ X X) «(cn Y Y)»))", hint="Expected number, but cn is declared to return string.")
    failure(prefix + "X -> (+ (if true 2 3) (if «1» 2 3)))", hint=numeric, reason="Argument 1 of if requires boolean.")
    failure(prefix + 'X -> (+ X «"oops"»))', hint=string, reason=second)
    failure(prefix + 'X -> (+ «"bad"» "bad"))', hint=string, reason=first)
    failure(prefix + 'X ->\r\n\t(let Y "é" (+ X «"é"»)))', hint=string, reason=second)
    failure(prefix + "0 -> 0 X -> «(= X X)»)", rule=2, hint=equality)
    failure(prefix + "X -> (if true 1 2) where «1.5»)", hint=numeric)
    failure(prefix + "«[X]» -> X)")
    failure('(define bad {number --> number --> number} X «"bad"» -> X)')
    failure(prefix + "X -> «(cases 1 1 true 2)»)", expansion=True)
    failure(prefix + "X -> (cases true «(= X X)» true 1))", hint=equality)
    failure('(+ 2 «"hello"»)', rule=None, hint=string, reason=second)
    boolean = "(define bad {number --> boolean} X -> "
    failure(boolean + "(= X «true»))", hint="Expected number, found a boolean literal.")
    failure(boolean + "(= true «X»))", hint="Expected boolean, but X is bound to number.")
    failure(prefix + 'X -> (let Y (cn "a" "b") (+ «Y» 3)))',
            hint="Expected number, but Y is bound to string.", reason=first)
    failure(prefix + "X -> (head «X»))", hint="Expected (list number), but X is bound to number.")
    failure(prefix + "X -> «(+ X)»)", hint="Expected number, but + is declared to return (number --> number).")
    failure(prefix + "X -> «(type X string)»)", hint="Expected number, but the annotation specifies string.")
    failure("(define bad { A --> A } X -> «1»)")
    failure(prefix + 'X -> (+ X (if true 1 «"x"»)))', hint=string)
    failure(prefix + 'X -> (+ X «(cn "a" "b")»))',
            hint="Expected number, but cn is declared to return string.", reason=second)
    # All signatures are available before the first body is checked.
    label = '(define label {number --> string} X -> "hi")\n'
    check = '(define check {number --> string --> number} X Y -> X)\n'
    result = "Expected number, but label is declared to return string."
    failure(prefix + "X -> (+ «(label X)» X))\n" + label, multi=True, hint=result, reason=first)
    failure(check + prefix + "X -> (check X «X»))", multi=True,
            hint="Expected string, but X is bound to number.", reason="Argument 2 of check requires string.")
    failure(check + prefix + 'X -> (check «"s"» "a"))', multi=True,
            hint=string, reason="Argument 1 of check requires number.")
    assert run('(trap-error (study.load "broken.shen") (/. E 0)) '
               '(= [(tc?) (value study.file) (value shen-jit.module.*checking-file*)] [false "" ""])')[-1] == "true"
    source.write_text(prefix + "X -> (+ X 1))")
    assert run('(study.load "broken.shen") (bad 1)')[-1] == "2"
    (root / "caller.shenmod").write_text(
        '(shen.module (version 1) (name caller) (sources tc- "caller.shen" tc+ "use.shen"))')
    (root / "caller.shen").write_text('(module.load "broken.shenmod")')
    (root / "use.shen").write_text('(define use { number --> number } X -> (bad X))')
    assert run('(module.load "caller.shenmod") (use 1)')[-1] == "2"
    source.write_text(prefix + 'X -> (+ X "bad"))')
    err = run('(module.load "caller.shenmod")', status=1)
    assert "broken.shen:1:45 [44,49)" in "\n".join(err), err
    assert run('(trap-error (module.load "broken.shenmod") (/. E 0)) '
               '(= [(tc?) (value study.file) (value shen-jit.module.*checking-file*)] [false "" ""])')[-1] == "true"
    source.write_text('(shen.x.namespace who (define bad {number --> number} X -> (+ X "oops")))')
    err = run('(module.load "broken.shenmod")', status=1)
    assert "who.bad" in err[0] and "broken.shen:1:65 [64,70)" in err[2], err
    source.write_text('(define bad {number --> number} X -> (+ X "oops"))')
    # A trap observes the extended message only in the opt-in image.
    probe = '(trap-error (module.load "broken.shenmod") (/. E (error-to-string E)))'
    assert "broken.shen:" in "\n".join(run(probe))
    plain = subprocess.check_output([binary, "eval", "-e", probe], cwd=root, text=True,
                                    env={k: v for k, v in os.environ.items() if k != "SHEN_JIT_IMAGE"})
    assert "type error in rule 1 of bad" in plain and "broken.shen:" not in plain, plain

    # The ordinary origin marker still scopes evaluation of checked
    # definitions in the study loader.
    source.write_text('(define study-fail {number --> number} X -> (simple-error "boom"))')
    p = subprocess.run([binary, "eval", "-m", "broken.shenmod", "-e", "(study-fail 1)"],
                       cwd=root, capture_output=True, text=True, timeout=30,
                       env=dict(os.environ, SHEN_JIT_IMAGE=str(image), SHEN_JIT_TRACE_SOURCES="1"))
    assert p.returncode == 1 and "  in study-fail @ " in p.stderr and "broken.shen" in p.stderr, p

    # Exercise the generator on disposable port inputs. A changed
    # signature must fail even if the hook pattern no longer matches.
    shutil.copytree("tools/type-study", root / "tools/type-study")
    port = Path("build/port/shen-jit.kl")
    (root / port.parent).mkdir(parents=True)
    for name in ("shen-jit.forms", "shen-jit.typecheck", "shen-jit.module.load-source"):
        start = f"(defun {name} ("
        (root / port).write_text(port.read_text().replace(start, start + "Extra ", 1))
        p = subprocess.run([binary, "script", "tools/type-study/build.shen",
                            kernel], cwd=root,
                           capture_output=True, text=True, timeout=30)
        assert p.returncode == 1 and f"structure in {name} " in p.stderr, p

for mode in ("+", "-"):
    result = subprocess.check_output(
        [binary, "eval", "-e", f"(optimise {mode})", "-m", "tests/typed/loops.shenmod",
         "-e", "(loop-triangle 3 0)"], text=True, env=dict(os.environ, SHEN_JIT_IMAGE=str(image)))
    assert result.splitlines()[-1] == "6", result
print("type study passed")
