"""Call-site and inline-chain behavior through the stock launcher."""
import subprocess


def cases():
    # The return address identifies the caller's inlined bodies, and
    # the active helper identifies the callee's innermost inlined body.
    leaf = """(shen-jit.install [defun site-leaf [code site-leaf 1 4 []
                  [[inline leaf-body 1] [prim 3 shen-jit.backtrace] [return 3]] []]])"""
    yield f"""(do {leaf}
        (let F (shen-jit.install [code site-parent 1 7 []
                [[move 5 2] [inline outer 3] [inline inner 1]
                 [call 2 3 site-leaf 1] [return 2]] []]) (F 0)))""", (
        "[leaf-body site-leaf inner outer site-parent]")
    # Tail transfers remove the caller, including its inline chain.
    yield f"""(do {leaf}
        (let F (shen-jit.install [code site-parent 1 3 []
                [[inline outer 1] [tail-call 0 site-leaf 1]] []]) (F 0)))""", "[leaf-body site-leaf]"
    # A catch resumes outside the span containing the failing helper.
    yield """(let F (shen-jit.install [code site-handler 1 4 []
                [[push-handler 0] [inline failed 1] [prim 3 hd 2] [pop-handler] [return 3]
                 [label 0] [exception 3] [inline recovered 1] [prim 3 shen-jit.backtrace]
                 [return 3]] []]) (F 0))""", "[recovered site-handler]"
    # Inner marker expires while the outer one survives a moving GC.
    yield """(let F (shen-jit.install [code site-expire 1 4 []
                [[inline outer 3] [inline inner 1] [prim 3 shen-jit.collect]
                 [prim 3 shen-jit.backtrace] [return 3]] []]) (F 0))""", "[outer site-expire]"


def check(guest, host, evaluate):
    for expression, expected in cases():
        assert evaluate(host, [expression]).strip() == expected
        assert evaluate(guest, [expression]).strip() == expected
    error = """(let F (shen-jit.install [code site-fail 1 4 []
                [[inline outer 2] [inline inner 1] [prim 3 hd 2] [return 3]] []]) (F 0))"""
    for exe in (host, guest):
        result = subprocess.run([exe, "eval", "-e", error], capture_output=True, timeout=10)
        assert result.returncode == 1 and not result.stdout
        assert result.stderr == (b"shen-jit: uncaught error: hd: 0 is not a pair\n"
                                 b"  in inner\n  in outer\n  in site-fail\n"), result
    print("5 caller, tail, catch, collection and uncaught trace cases matched")
