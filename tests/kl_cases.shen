\\ Run the cases of tests/kl/ in the launcher, whichever runtime it has.
\\
\\   shen-jit script tests/kl_cases.shen FILE...
\\
\\ A file holds (value Expected Form), (error Form) and (error Prefix Form), described in
\\ tests/kl/eval-cases.kl, and definitions, which the cases after them use. tests/test_kl.c runs the
\\ same cases over the C runtime alone. A case may set *hush*, so what is printed here clears it.

(define kl-cases.read
  File -> (kl-cases.literals (compile (/. X (shen.<s-exprs> X)) (read-file-as-bytelist File))))

\\ Shen's reader gives the smallest fixnum as a float.
(define kl-cases.literals
  [X | Y] -> [(kl-cases.literals X) | (kl-cases.literals Y)]
  X -> (- -2305843009213693951 1) where (and (number? X) (= (str X) "-2.305843009213694e18"))
  X -> X)

\\ An integer and a float differ, though = takes them as equal. A float literal is as near as Shen's
\\ reader makes it, which may be a bit or two away.
(define kl-cases.same?
  [X | Xs] [Y | Ys] -> (and (kl-cases.same? X Y) (kl-cases.same? Xs Ys))
  X Y -> (and (= (shen-jit.fixnum? X) (shen-jit.fixnum? Y))
              (or (= X Y) (and (not (integer? X)) (kl-cases.near? X Y))))
         where (and (number? X) (number? Y))
  X Y -> (= X Y))

(define kl-cases.near?
  X Y -> (let D (- X Y)
              Most (* (if (< Y 0) (- 0 Y) Y) 0.000000000000001)
           (and (<= D Most) (<= (- 0 Most) D))))

(define kl-cases.prefix?
  "" _ -> true
  (@s A P) (@s A S) -> (kl-cases.prefix? P S)
  _ _ -> false)

(define kl-cases.problem
  [value Want Form] -> (let Got (shen-jit.eval-kl Form)
                         (if (kl-cases.same? Got Want) none (make-string "got ~S" Got)))
  [error Form] -> (kl-cases.problem [error "" Form])
  [error Prefix Form] -> (let Raised (trap-error (do (shen-jit.eval-kl Form) none)
                                                 (/. E [(error-to-string E)]))
                           (if (= Raised none)
                               "no error raised"
                               (if (kl-cases.prefix? Prefix (hd Raised)) none (hd Raised))))
  _ -> "not a case")

(define kl-cases.failures
  N Case -> (let Problem (trap-error (kl-cases.problem Case) (/. E (error-to-string E)))
              (if (= Problem none)
                  0
                  (do (set *hush* false)
                      (output "FAIL ~A: ~A: ~R~%" N Problem Case)
                      1))))

(define kl-cases.run
  [] N Failed -> (do (set *hush* false)
                     (output "~%~A passed, ~A failed~%" (- N Failed) Failed)
                     Failed)
  [Comment | Cases] N Failed -> (kl-cases.run Cases N Failed) where (string? Comment)
  [[defun | Rest] | Cases] N Failed -> (do (shen-jit.eval-kl [defun | Rest])
                                           (kl-cases.run Cases N Failed))
  \\ True of the C test program only. A launcher would save itself and exit.
  [[error "save-executable: not running from an executable" _] | Cases] N Failed ->
    (kl-cases.run Cases N Failed)
  [Case | Cases] N Failed -> (kl-cases.run Cases (+ N 1) (+ Failed (kl-cases.failures (+ N 1) Case))))

(kl-cases.run (mapcan (function kl-cases.read) (tl (value *argv*))) 0 0)
