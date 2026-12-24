"""A document handle borrows sealed bytes for its arena's lifetime only."""
from pathlib import Path
from tempfile import TemporaryDirectory

from support import NEW, NATIVE, host, launch, run as execute

DOCUMENT = """
(defstruct document (source : usize))
(value document)
(returns-from contents 1)
(define contents {(arena u8) --> document --> (slice u8)}
  A Doc -> (buffer.sealed A (document.source Doc)))
"""

VERIFY = """
(returns-from read-source 1)
(define read-source {(arena u8) --> usize --> (slice u8)}
  A H -> (contents A (document.make H)))

(define check {(arena u8) --> i32}
  A ->
    (let H (buffer.new A)
         Doc (document.make H)
         _ (buffer.push A H 42)
         Before (contents A Doc)
         _ (buffer.seal A H)
         After (read-source A H)
      (if (and (= (length Before) 0)
               (= (length (contents A (document.make 0))) 0)
               (= (buffer.push A H 1) -1)
               (< 0 (length After)))
          (i32.from-u8 (at After 0))
          7)))
"""


def run():
    linux = NATIVE.startswith("linux")
    system = "linux" if linux else "macos"
    args = ("compile.shen", NATIVE) if linux else ("macos.shen",)
    signature = "{i32 --> usize --> i32} N _" if linux else "{i32 --> i32} N"
    with TemporaryDirectory() as tmp:
        root = Path(tmp)
        source, dest = root / "borrow.shen", root / "image"

        def check(forms, reason=None, modules="buffer"):
            body = "42" if reason else "(arena.with (usize.of 4096) (fn check))"
            source.write_text(f"({system} {modules})\n{forms}\n(define main {signature} -> {body})")
            dest.write_bytes(b"previous")
            host(NEW, *args, source, dest, reject=reason)
            if reason:
                assert dest.read_bytes() == b"previous"
            else:
                execute(launch(root, "borrow", dest.read_bytes()), 42)

        check(DOCUMENT + VERIFY)
        denied = b"cannot prove result borrows a sealed buffer"
        check("""(returns-from fake 1)
(define fake {(arena u8) --> usize --> (slice u8)} A H -> (bytes "fake"))""", denied)
        check("""(returns-from other 1)
(define other {(arena u8) --> (arena u8) --> (slice u8)}
  A B -> (buffer.sealed B 1))""", denied)
        check("""(returns-from buffer.sealed 1)
(define buffer.sealed {(arena u8) --> usize --> (slice u8)}
  A H -> (buffer.sealed A H))""", denied, "arena")
        check("""(returns-from first-view 1)
(define first-view {(arena u8) --> usize --> (slice u8)} A H -> (second-view A H))
(returns-from second-view 1)
(define second-view {(arena u8) --> usize --> (slice u8)} A H -> (first-view A H))""", denied)
        check("""(returns-from identity 2)
(define identity {(arena u8) --> (slice u8) --> (slice u8)} A B -> B)
(returns-from fake 1)
(define fake {(arena u8) --> (slice u8) --> (slice u8)} A B -> (identity A B))""", denied)
        check(DOCUMENT + """
(define wrong {(arena u8) --> document --> document --> i32}
  A Doc Other ->
    (let B (contents A Doc)
         C (contents A Other)
      (if (< 0 (length B)) (i32.from-u8 (at C 0)) 0)))""", b"unproved")
        check(DOCUMENT + """
(define write {(arena u8) --> document --> i32}
  A Doc -> (do (put-byte (contents A Doc) 0 1) 0))""", b"type error")


if __name__ == "__main__":
    run()
