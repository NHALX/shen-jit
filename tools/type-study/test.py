"""Run from the repository root after building the study image."""

import os
from pathlib import Path
import subprocess
import tempfile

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
    assert trace[0] == msg, (text, trace)
    expected = f"  @ {filename}:{label}"
    if hint:
        expected += " " + hint
    assert expected in trace, (text, trace, expected)
    if reason:
        assert "    " + reason in trace, (text, trace, reason)


with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    source = root / filename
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
print("type study passed")
